import Foundation
import Observation
import os.log

private let logger = Logger(subsystem: "MiBar", category: "LightStore")

nonisolated enum LightConfigurationError: LocalizedError, Sendable {
    case invalidHost
    case invalidToken

    var errorDescription: String? {
        switch self {
        case .invalidHost:
            return String(localized: "请输入有效的 IPv4 地址，例如 192.168.1.100")
        case .invalidToken:
            return String(localized: "Token 应为 32 位十六进制字符")
        }
    }
}

@MainActor
@Observable
final class LightStore {
    var host: String
    var tokenHex: String
    var model: String
    var state = LightState()
    var statusText = String(localized: "尚未连接")
    var isConnected = false
    var isWorking = false
    var isEditingConfiguration: Bool
    var qrImageData: Data?
    var qrLoginURL: URL?
    var cloudDevices: [XiaomiCloudDevice] = []
    var scannedCloudThermometers: [CloudThermometerRecord] = []
    var cloudLoginStatus = ""
    var isCloudLoginActive = false
    var isWaitingExternalBrowserLogin = false
    private(set) var isDiscovering = false
    /// 动态解析得到的型号能力描述（内置型号为 nil）。
    private var resolvedProfile: LightProfile?
    /// 型号规格解析失败时的提示文案；成功或内置型号时为 nil。
    private(set) var profileResolutionNotice: String?
    var onThermometerDiscovered: (@MainActor (XiaomiCloudDevice, String) -> Void)?
    var onCloudThermometersDiscovered: (@MainActor ([CloudThermometerRecord]) -> Void)?

    /// 是否已配置挂灯
    var isLightConfigured: Bool {
        isConfigured
    }

    /// 外部指定跳转进入详情页的温湿度计 MAC
    var targetDetailDeviceMAC: String? = nil

    private var client: MiIOClient?
    private var hasStarted = false
    private var lastRefreshAt = Date.distantPast
    private var activeOperations = 0
    private var brightnessTask: Task<Void, Never>?
    private var temperatureTask: Task<Void, Never>?
    private var modeTask: Task<Void, Never>?
    private var delayRefreshTask: Task<Void, Never>?
    private var backgroundSyncTask: Task<Void, Never>?
    private var consecutiveSyncFailures = 0
    private var lastLocalControlAt = Date.distantPast
    private var lastAutoDiscoveryAt = Date.distantPast
    private var brightnessRevision = 0
    private var temperatureRevision = 0
    private var delayRevision = 0
    private var settingsRevision = 0
    /// 最近一次已预约的延时提醒剩余分钟数，避免重复预约同一条提醒。
    private var scheduledDelayReminderRemain: Int?
    private var cloudLoginTask: Task<Void, Never>?
    private var activeCloudClient: XiaomiCloudClient?
    private var cloudLoginGeneration = 0

    /// 从本机偏好设置恢复设备配置（Token 由 LocalConfigStore 从钥匙串读取或迁移）。
    init() {
        let savedHost = UserDefaults.standard.string(forKey: "deviceHost") ?? ""
        let savedToken = LocalConfigStore.readToken() ?? ""
        let savedModel = LocalConfigStore.readDeviceModel()
        host = savedHost
        tokenHex = savedToken
        model = savedModel
        let hasValidSavedConfiguration = !savedHost.isEmpty
            && savedHost.isValidIPv4Address
            && Self.isValidToken(savedToken)
        isEditingConfiguration = !hasValidSavedConfiguration
        logger.info("🚀 [LightStore] 初始化: 读取到已存 IP='\(savedHost)', Token已读取=\(!savedToken.isEmpty), 型号='\(savedModel)', 进入配置页=\(self.isEditingConfiguration)")
        if hasValidSavedConfiguration {
            do {
                client = try MiIOClient(host: savedHost, tokenHex: savedToken)
                logger.info("✅ [LightStore] 成功创建 MiIOClient: IP=\(savedHost)")
            } catch {
                logger.error("❌ [LightStore] 创建 MiIOClient 失败: \(error.localizedDescription)")
            }
        }
    }

    /// 根据识别到的型号展示对应名称。
    var displayName: String {
        LightHardwareModel.displayName(for: model)
    }

    /// 当前型号的能力描述（色温范围、官方模式、延时关灯、型号专属能力）。
    var profile: LightProfile {
        resolvedProfile ?? LightHardwareModel.profile(for: model)
    }

    /// 当前型号支持的色温范围。
    var colorTemperatureRange: ClosedRange<Int> {
        profile.colorTemperatureRange
    }

    /// 当前型号是否支持延时关灯。
    var supportsDelayOff: Bool {
        profile.supportsDelayOff
    }

    /// 设备是否处于离线/不可达状态（后台连续失败或最近一次刷新失败）。
    var isDeviceOffline: Bool {
        consecutiveSyncFailures >= 3
    }

    /// 当前型号是否具备可在「型号专属设置」中展示的能力。
    var supportsModelSpecificSettings: Bool {
        profile.supportsModelSpecificSettings
    }

    /// 判断当前 IP 输入是否为有效 IPv4 地址。
    var isHostInputValid: Bool {
        host.isValidIPv4Address
    }

    /// 判断当前 Token 输入是否为 32 位十六进制字符。
    var isTokenInputValid: Bool {
        Self.isValidToken(tokenHex)
    }

    /// 判断当前 IP 和 token 是否已完整且格式有效。
    var isConfigured: Bool {
        isHostInputValid && isTokenInputValid
    }

    private static func isValidToken(_ rawToken: String) -> Bool {
        let normalized = rawToken.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return normalized.count == 32 && Data(hexString: normalized)?.count == 16
    }

    /// 启动时只执行一次初次刷新，避免启动任务与面板出现任务重复请求设备。
    func start() async {
        startBackgroundSync()
        guard !hasStarted else { return }
        guard isConfigured else {
            logger.info("ℹ️ [LightStore] 设备尚未完整配置，跳过初次连接刷新")
            return
        }
        hasStarted = true
        logger.info("🔄 [LightStore] 启动并初次刷新设备状态...")
        await refresh()
    }

    /// 打开面板或从睡眠唤醒时按节流间隔自动刷新一次状态。
    func refreshIfNeeded(minInterval: TimeInterval = 3) async {
        guard isConfigured, client != nil, !isWorking else { return }
        guard Date().timeIntervalSince(lastRefreshAt) >= minInterval else { return }
        await refresh()
    }

    /// 校验并保存 IP/token，随后立即验证连接。返回是否保存成功。
    @discardableResult
    func saveConfiguration() async -> Bool {
        logger.info("💾 [LightStore] 正在保存配置: host='\(self.host)', token长度=\(self.tokenHex.count)")
        do {
            try applyConfiguration(host: host, token: tokenHex, dismissConfiguration: false)
            await refresh()
            return isConnected
        } catch {
            logger.error("❌ [LightStore] 保存配置失败: \(error.localizedDescription)")
            show(error)
            return false
        }
    }

    /// 把 IP/token 写入内存和本地存储，不立刻访问局域网；格式错误时抛出可展示错误。
    func applyConfiguration(
        host rawHost: String,
        token rawToken: String,
        model rawModel: String? = nil,
        dismissConfiguration: Bool = true
    ) throws {
        let normalizedHost = rawHost.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedToken = rawToken.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        if normalizedHost.isEmpty {
            cancelPendingControlTasks()
            stopDelayRefreshTask()
            resetDelayReminder()
            consecutiveSyncFailures = 0
            lastAutoDiscoveryAt = .distantPast
            client = nil
            isEditingConfiguration = true
            isConnected = false
            isWorking = false
            activeOperations = 0
            state = LightState()
            resetResolvedProfile()
            lastRefreshAt = .distantPast
            statusText = String(localized: "尚未连接")
            host = normalizedHost
            tokenHex = normalizedToken
            model = ""
            UserDefaults.standard.removeObject(forKey: "deviceHost")
            LocalConfigStore.deleteDeviceModel()
            if Self.isValidToken(normalizedToken) {
                LocalConfigStore.saveToken(normalizedToken)
            } else {
                LocalConfigStore.deleteToken()
            }
            logger.info("ℹ️ [LightStore] 配置已清空或 IP 为空")
            return
        }

        guard normalizedHost.isValidIPv4Address else {
            throw LightConfigurationError.invalidHost
        }
        guard Self.isValidToken(normalizedToken) else {
            throw LightConfigurationError.invalidToken
        }

        let previousHost = host
        let previousModel = model
        host = normalizedHost
        tokenHex = normalizedToken
        if let rawModel {
            let normalizedModel = rawModel.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            model = normalizedModel
            LocalConfigStore.saveDeviceModel(normalizedModel)
        } else if previousHost != normalizedHost {
            model = ""
            LocalConfigStore.deleteDeviceModel()
        }
        if model != previousModel {
            resetResolvedProfile()
        }

        let newClient = try MiIOClient(host: normalizedHost, tokenHex: normalizedToken)
        LocalConfigStore.saveToken(normalizedToken)
        UserDefaults.standard.set(normalizedHost, forKey: "deviceHost")
        client = newClient
        consecutiveSyncFailures = 0
        lastAutoDiscoveryAt = .distantPast
        if dismissConfiguration {
            isEditingConfiguration = false
        }
        logger.info("✅ [LightStore] 成功写入新配置到本地存储: host=\(normalizedHost), model=\(self.model)")
    }

    /// 删除本机保存的 IP/token，方便重新扫码或手工配置。
    func clearConfiguration() {
        logger.info("🗑️ [LightStore] 正在清除本机配置...")
        cancelCloudQRLogin()
        cancelPendingControlTasks()
        stopDelayRefreshTask()
        resetDelayReminder()
        consecutiveSyncFailures = 0
        lastAutoDiscoveryAt = .distantPast
        host = ""
        tokenHex = ""
        model = ""
        client = nil
        isConnected = false
        isWorking = false
        activeOperations = 0
        state = LightState()
        resetResolvedProfile()
        isEditingConfiguration = true
        targetDetailDeviceMAC = nil
        cloudLoginStatus = ""
        lastRefreshAt = .distantPast
        UserDefaults.standard.removeObject(forKey: "deviceHost")
        LocalConfigStore.deleteToken()
        LocalConfigStore.deleteDeviceModel()
        statusText = String(localized: "已删除本机配置")
        logger.info("✅ [LightStore] 已成功清除本地配置")
    }

    /// 导入用户选中的灯具 IP/token 并交给现有配置流程保存。
    func importCloudDevice(_ device: XiaomiCloudDevice) async {
        guard device.isLight || LightHardwareModel.supportedIdentifiers.contains(device.model) else { return }
        logger.info("📥 [LightStore] 导入云端灯具: name=\(device.name), model=\(device.model), IP=\(device.localIP)")
        qrImageData = nil
        qrLoginURL = nil
        let normalizedIP = device.localIP.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedToken = device.token.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let normalizedModel = device.model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        if normalizedIP.isEmpty || !normalizedIP.isValidIPv4Address {
            cancelPendingControlTasks()
            stopDelayRefreshTask()
            resetDelayReminder()
            consecutiveSyncFailures = 0
            lastAutoDiscoveryAt = .distantPast
            client = nil
            isConnected = false
            isWorking = false
            activeOperations = 0
            state = LightState()
            resetResolvedProfile()
            lastRefreshAt = .distantPast
            statusText = String(localized: "请先填写设备配置")
            host = normalizedIP
            tokenHex = normalizedToken
            model = normalizedModel
            isEditingConfiguration = true
            UserDefaults.standard.removeObject(forKey: "deviceHost")
            if Self.isValidToken(normalizedToken) {
                LocalConfigStore.saveToken(normalizedToken)
            } else {
                LocalConfigStore.deleteToken()
            }
            LocalConfigStore.saveDeviceModel(normalizedModel)
            cloudLoginStatus = String(localized: "已导入 \(device.name) 的 token，请填写有效的 IPv4 地址后保存")
            return
        }

        do {
            try applyConfiguration(
                host: normalizedIP,
                token: normalizedToken,
                model: normalizedModel,
                dismissConfiguration: false
            )
            cloudLoginStatus = String(localized: "已导入 \(device.name)")
            await refresh()
        } catch {
            host = normalizedIP
            tokenHex = normalizedToken
            model = normalizedModel
            isEditingConfiguration = true
            LocalConfigStore.saveDeviceModel(normalizedModel)
            cloudLoginStatus = String(localized: "已填入 \(device.name) 的 IP 和 token，请点击保存并连接")
            logger.error("❌ [LightStore] 导入云端台灯失败: \(error.localizedDescription)")
            show(error)
        }
    }

    /// 启动原生小米二维码登录并等待设备导入。
    func startCloudQRLogin() {
        logger.info("📲 [LightStore] 启动米家二维码扫码登录流程...")
        cloudLoginTask?.cancel()
        if let existingClient = activeCloudClient {
            activeCloudClient = nil
            Task { await existingClient.invalidate() }
        }
        cloudLoginGeneration += 1
        let generation = cloudLoginGeneration
        qrImageData = nil
        qrLoginURL = nil
        cloudDevices = []
        scannedCloudThermometers = []
        cloudLoginStatus = String(localized: "正在向小米获取二维码…")
        isCloudLoginActive = true
        isWaitingExternalBrowserLogin = false
        cloudLoginTask = Task { [weak self] in
            await self?.performCloudQRLogin(generation: generation)
        }
    }

    /// 标记用户已跳转至外部浏览器完成登录，避免菜单栏弹窗失焦关闭时误停轮询。
    func markExternalBrowserLoginOpened() {
        isWaitingExternalBrowserLogin = true
    }

    /// 取消当前二维码登录并清除短期会话界面。
    func cancelCloudQRLogin(silent: Bool = false) {
        logger.info("🚫 [LightStore] 取消米家二维码登录 (silent=\(silent))")
        cloudLoginGeneration += 1
        cloudLoginTask?.cancel()
        cloudLoginTask = nil
        if let existingClient = activeCloudClient {
            activeCloudClient = nil
            Task { await existingClient.invalidate() }
        }
        qrImageData = nil
        qrLoginURL = nil
        cloudDevices = []
        scannedCloudThermometers = []
        cloudLoginStatus = silent ? "" : String(localized: "扫码登录已取消")
        isCloudLoginActive = false
        isWaitingExternalBrowserLogin = false
    }

    /// 从台灯刷新电源、亮度和色温状态，首次连接时自动识别型号。
    func refresh() async {
        guard let client else {
            isEditingConfiguration = true
            statusText = String(localized: "请先填写设备配置")
            logger.warning("⚠️ [LightStore] 尝试刷新但客户端未初始化 (client == nil)")
            return
        }
        lastRefreshAt = Date()
        logger.info("🔄 [LightStore] 开始刷新台灯状态...")
        beginOperation(message: String(localized: "正在连接…"))
        defer { endOperation() }
        // 首次连接先识别型号，动态型号再解析规格，确保后续读取使用正确的 siid/piid 与能力。
        if model.isEmpty {
            await detectModelIfNeeded(using: client)
        }
        if !model.isEmpty,
           !LightHardwareModel.isBuiltInModel(model),
           resolvedProfile == nil,
           MiIOSpecCache.shared.cachedProfile(for: model) == nil {
            await ensureProfileResolved(forceRefresh: false)
        }
        do {
            let requestedProfile = profile
            let hasKnownModel = !model.isEmpty
            var fresh = try await client.getState(profile: requestedProfile)
            // 型号已知时保留瞬时读取失败的可选能力字段，避免设置项闪烁消失。
            if hasKnownModel, profile == requestedProfile {
                fresh.preserveMissingCapabilities(from: state)
            }
            state = fresh
            consecutiveSyncFailures = 0
            isConnected = true
            statusText = String(localized: "已通过局域网连接")
            logger.info("✅ [LightStore] 台灯连接成功并已同步状态")
            syncDelayRefreshTask()
            syncDelayReminder()
            recordUsageSample()
        } catch {
            logger.error("❌ [LightStore] 刷新台灯失败: \(error.localizedDescription)")
            consecutiveSyncFailures = max(consecutiveSyncFailures, 3)
            show(error)
        }
    }

    /// 型号未知时通过 `miIO.info` 读取并保存，失败不影响正常控制。
    private func detectModelIfNeeded(using client: MiIOClient) async {
        do {
            let info = try await client.getDeviceInfo()
            // 等待期间用户可能已切换设备，避免把旧台灯型号写入新配置。
            guard self.client === client else { return }
            let detected = info.model?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
            guard !detected.isEmpty else { return }
            if model != detected {
                resetResolvedProfile()
            }
            model = detected
            LocalConfigStore.saveDeviceModel(detected)
            logger.info("🏷️ [LightStore] 已识别台灯型号: \(detected), 显示名称: \(self.displayName)")
        } catch {
            logger.warning("⚠️ [LightStore] 读取台灯型号失败，保留默认名称: \(error.localizedDescription)")
        }
    }

    // MARK: - 型号规格解析

    /// 清空动态解析的 profile 与提示（型号/配置变化时调用）。
    private func resetResolvedProfile() {
        resolvedProfile = nil
        profileResolutionNotice = nil
    }

    /// 确保当前型号的 profile 已解析：内置型号直接使用内置能力，其他型号优先读缓存，否则在线解析。
    private func ensureProfileResolved(forceRefresh: Bool) async {
        let normalizedModel = LightHardwareModel.normalize(model)
        guard !normalizedModel.isEmpty else { return }
        if LightHardwareModel.isBuiltInModel(normalizedModel) {
            resolvedProfile = nil
            profileResolutionNotice = nil
            return
        }
        if !forceRefresh, let cached = MiIOSpecCache.shared.cachedProfile(for: normalizedModel) {
            resolvedProfile = cached
            profileResolutionNotice = nil
            return
        }
        do {
            let resolved = try await MiIOSpecService.shared.resolveProfile(
                for: normalizedModel,
                forceRefresh: forceRefresh
            )
            guard LightHardwareModel.normalize(model) == normalizedModel else { return }
            resolvedProfile = resolved.profile
            profileResolutionNotice = nil
            logger.info("🧩 [LightStore] 已解析型号规格: model=\(normalizedModel), 来源=\(resolved.fromCache ? "缓存" : "在线"), 模式数=\(resolved.profile.modes.count), 延时=\(resolved.profile.supportsDelayOff)")
        } catch {
            guard LightHardwareModel.normalize(model) == normalizedModel else { return }
            resolvedProfile = nil
            profileResolutionNotice = String(localized: "未获取到该型号的 MIoT 规格，部分功能不可用（仅支持开关/亮度/色温）")
            logger.warning("⚠️ [LightStore] 解析型号规格失败: model=\(normalizedModel), \(error.localizedDescription)")
        }
    }

    /// 手动重试解析当前型号规格；成功后刷新状态以补齐模式/延时等属性。
    func retryProfileResolution() async {
        guard isConfigured, client != nil else { return }
        await ensureProfileResolved(forceRefresh: true)
        if resolvedProfile != nil {
            await refresh()
        }
    }

    /// 切换台灯电源，并只在设备确认后更新界面状态。
    func setPower(_ isOn: Bool) async {
        guard let client else { return }
        beginOperation(message: isOn ? String(localized: "正在开灯…") : String(localized: "正在关灯…"))
        defer { endOperation() }
        do {
            try await client.setPower(isOn, profile: profile)
            state.isOn = isOn
            isConnected = true
            lastRefreshAt = Date()
            statusText = isOn ? String(localized: "台灯已开启") : String(localized: "台灯已关闭")
            if !isOn {
                // 提前关灯时撤销尚未触发的延时提醒（设备通常也会同步取消延时）。
                resetDelayReminder()
            }
            recordUsageSample()
        } catch {
            show(error)
        }
    }

    /// 防抖安排亮度写入，避免拖动滑块时持续轰炸设备。
    func scheduleBrightness(_ value: Int) {
        let clamped = min(max(value, 1), 100)
        let resetsMode = shouldResetModeForManualAdjustment
        lastLocalControlAt = Date()
        state.brightness = clamped
        if resetsMode, let freeMode = profile.freeModeValue {
            state.mode = freeMode
        }
        brightnessRevision += 1
        let revision = brightnessRevision
        modeTask?.cancel()
        modeTask = nil
        brightnessTask?.cancel()
        brightnessTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else { return }
            await self?.commitBrightness(clamped, revision: revision, resetMode: resetsMode)
        }
    }

    /// 防抖安排色温写入，避免拖动滑块时持续轰炸设备。
    func scheduleColorTemperature(_ value: Int) {
        let range = colorTemperatureRange
        let clamped = min(max(value, range.lowerBound), range.upperBound)
        let resetsMode = shouldResetModeForManualAdjustment
        lastLocalControlAt = Date()
        state.colorTemperature = clamped
        if resetsMode, let freeMode = profile.freeModeValue {
            state.mode = freeMode
        }
        temperatureRevision += 1
        let revision = temperatureRevision
        modeTask?.cancel()
        modeTask = nil
        temperatureTask?.cancel()
        temperatureTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else { return }
            await self?.commitColorTemperature(clamped, revision: revision, resetMode: resetsMode)
        }
    }

    /// 设备处于固定灯光模式时，手动调亮度/色温需同时切回自由调节模式，设备才会按写入值生效。
    private var shouldResetModeForManualAdjustment: Bool {
        guard let freeMode = profile.freeModeValue else { return false }
        return state.mode != freeMode
    }

    /// 切换官方灯光模式：必要时先开灯，写入 mode 后回读设备实际应用的亮度与色温。
    func selectMode(_ value: Int) {
        guard profile.supportsModes else { return }
        cancelPendingControlTasks()
        brightnessRevision += 1
        temperatureRevision += 1
        let expectedBrightnessRev = brightnessRevision
        let expectedTempRev = temperatureRevision
        let needsPowerOn = !state.isOn
        let previousMode = state.mode
        let previousPower = state.isOn
        let title = profile.modes.first(where: { $0.id == value })?.title ?? String(localized: "灯光模式")
        state.mode = value
        state.isOn = true

        modeTask = Task { [weak self] in
            guard let self, let client = self.client else { return }
            self.beginOperation(message: String(localized: "正在切换到\(title)…"))
            defer { self.endOperation() }
            var didTurnOn = false
            do {
                if needsPowerOn {
                    try await client.setPower(true, profile: self.profile)
                    didTurnOn = true
                }
                try await client.setMode(value, profile: self.profile)
                // 设备应用模式可能异步更新亮度与色温：短轮询直到回读到目标模式或重试耗尽。
                var syncedState: LightState?
                for attempt in 0..<3 {
                    try? await Task.sleep(for: .milliseconds(attempt == 0 ? 350 : 300))
                    guard !Task.isCancelled,
                          expectedBrightnessRev == self.brightnessRevision,
                          expectedTempRev == self.temperatureRevision else { return }
                    guard let candidate = try? await client.getState(profile: self.profile) else { continue }
                    syncedState = candidate
                    if candidate.mode == value { break }
                }
                guard !Task.isCancelled,
                      expectedBrightnessRev == self.brightnessRevision,
                      expectedTempRev == self.temperatureRevision else { return }
                if let syncedState {
                    self.state = syncedState
                }
                self.isConnected = true
                self.lastRefreshAt = Date()
                self.statusText = title
            } catch is CancellationError {
                return
            } catch {
                guard expectedBrightnessRev == self.brightnessRevision,
                      expectedTempRev == self.temperatureRevision else { return }
                self.state.mode = previousMode
                // 开灯请求已成功时保留真实电源状态，避免界面显示与设备不一致。
                self.state.isOn = didTurnOn ? true : previousPower
                self.show(error)
            }
        }
    }

    /// 将最终亮度写入设备，并阻止旧任务覆盖新状态。
    private func commitBrightness(_ value: Int, revision: Int, resetMode: Bool) async {
        guard revision == brightnessRevision, let client else { return }
        beginOperation(message: String(localized: "正在调整亮度…"))
        defer { endOperation() }
        do {
            try await client.setBrightness(value, profile: profile, resetMode: resetMode)
            guard revision == brightnessRevision else { return }
            isConnected = true
            lastRefreshAt = Date()
            statusText = String(localized: "亮度 \(value)%")
        } catch {
            guard revision == brightnessRevision else { return }
            show(error)
        }
    }

    /// 将最终色温写入设备，并阻止旧任务覆盖新状态。
    private func commitColorTemperature(_ value: Int, revision: Int, resetMode: Bool) async {
        guard revision == temperatureRevision, let client else { return }
        beginOperation(message: String(localized: "正在调整色温…"))
        defer { endOperation() }
        do {
            try await client.setColorTemperature(value, profile: profile, resetMode: resetMode)
            guard revision == temperatureRevision else { return }
            isConnected = true
            lastRefreshAt = Date()
            statusText = String(localized: "色温 \(value)K")
        } catch {
            guard revision == temperatureRevision else { return }
            show(error)
        }
    }

    // MARK: - 延时关灯

    /// 开启延时关灯（1–60 分钟），需在台灯开启状态下使用。
    func setDelayOff(minutes: Int) async {
        guard let client, profile.supportsDelayOff, state.isOn else { return }
        let clamped = min(max(minutes, 1), 60)
        delayRevision += 1
        let revision = delayRevision
        beginOperation(message: String(localized: "正在开启延时关灯…"))
        defer { endOperation() }
        do {
            try await client.setDelayOff(minutes: clamped, profile: profile)
            guard revision == delayRevision else { return }
            state.delayEnabled = true
            state.delayMinutes = clamped
            state.delayRemainMinutes = clamped
            isConnected = true
            lastRefreshAt = Date()
            statusText = String(localized: "\(clamped) 分钟后关灯")
            syncDelayRefreshTask()
            syncDelayReminder()
        } catch {
            guard revision == delayRevision else { return }
            show(error)
        }
    }

    /// 取消延时关灯。
    func cancelDelayOff() async {
        guard let client, profile.supportsDelayOff else { return }
        delayRevision += 1
        let revision = delayRevision
        beginOperation(message: String(localized: "正在取消延时关灯…"))
        defer { endOperation() }
        do {
            try await client.cancelDelayOff(profile: profile)
            guard revision == delayRevision else { return }
            state.delayEnabled = false
            state.delayRemainMinutes = 0
            isConnected = true
            lastRefreshAt = Date()
            statusText = String(localized: "已取消延时关灯")
            stopDelayRefreshTask()
            resetDelayReminder()
        } catch {
            guard revision == delayRevision else { return }
            show(error)
        }
    }

    /// 延时关灯开启期间定时轮询剩余时间，结束后自动刷新整灯状态。
    private func syncDelayRefreshTask() {
        if state.delayEnabled {
            guard delayRefreshTask == nil else { return }
            delayRefreshTask = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(15))
                    guard !Task.isCancelled else { return }
                    guard let self else { return }
                    await self.pollDelayState()
                }
            }
        } else {
            stopDelayRefreshTask()
        }
    }

    private func stopDelayRefreshTask() {
        delayRefreshTask?.cancel()
        delayRefreshTask = nil
    }

    private func pollDelayState() async {
        guard let client, profile.supportsDelayOff else {
            stopDelayRefreshTask()
            return
        }
        let revision = delayRevision
        do {
            let status = try await client.getDelayState(profile: profile)
            guard revision == delayRevision else { return }
            let wasEnabled = state.delayEnabled
            state.delayEnabled = status.enabled
            state.delayMinutes = status.minutes
            state.delayRemainMinutes = status.remain
            syncDelayReminder()
            if wasEnabled && !status.enabled {
                // 倒计时结束设备已自动关灯，异步刷新完整状态（避免取消当前轮询任务影响刷新）。
                Task { [weak self] in
                    await self?.refresh()
                }
            } else if !status.enabled {
                stopDelayRefreshTask()
            }
        } catch {
            logger.warning("⚠️ [LightStore] 轮询延时关灯状态失败: \(error.localizedDescription)")
        }
    }

    // MARK: - 延时提醒与使用统计

    /// 根据当前延时状态预约或撤销本地提醒：开启时在结束前 1 分钟提醒，关闭时撤销。
    private func syncDelayReminder() {
        if state.delayEnabled {
            guard scheduledDelayReminderRemain != state.delayRemainMinutes else { return }
            scheduledDelayReminderRemain = state.delayRemainMinutes
            LightNotificationCenter.shared.scheduleDelayOffReminder(remainingMinutes: state.delayRemainMinutes)
        } else {
            resetDelayReminder()
        }
    }

    /// 撤销延时提醒并清空本地预约记录。
    private func resetDelayReminder() {
        scheduledDelayReminderRemain = nil
        LightNotificationCenter.shared.cancelDelayOffReminder()
    }

    /// 当前模式名称（用于使用统计）；未读取到模式时返回 nil。
    private var currentModeTitle: String? {
        guard let mode = state.mode else { return nil }
        return profile.modes.first(where: { $0.id == mode })?.title ?? String(localized: "模式 \(mode)")
    }

    /// 记录一次开灯/模式采样（约每 5 秒一次，用于近似使用统计）。
    private func recordUsageSample() {
        LightUsageStore.shared.recordSample(
            isOn: state.isOn,
            modeTitle: state.isOn ? (currentModeTitle ?? String(localized: "未识别模式")) : nil,
            at: Date()
        )
    }

    // MARK: - 型号专属设置

    /// 设置 lamp38 开/关灯渐变时间（秒，0.5 秒步进）。
    func setGradientTime(on: Double? = nil, off: Double? = nil) async {
        guard let client, let capability = profile.gradientTime else { return }
        let targetOn = capability.normalized(on ?? state.onGradientTime ?? capability.range.lowerBound)
        let targetOff = capability.normalized(off ?? state.offGradientTime ?? capability.range.lowerBound)
        let previousOn = state.onGradientTime
        let previousOff = state.offGradientTime
        state.onGradientTime = targetOn
        state.offGradientTime = targetOff
        settingsRevision += 1
        let revision = settingsRevision
        beginOperation(message: String(localized: "正在设置渐变时间…"))
        defer { endOperation() }
        do {
            try await client.setGradientTime(on: targetOn, off: targetOff, profile: profile)
            guard revision == settingsRevision else { return }
            isConnected = true
            lastRefreshAt = Date()
            statusText = String(localized: "渐变时间已更新")
        } catch {
            guard revision == settingsRevision else { return }
            state.onGradientTime = previousOn
            state.offGradientTime = previousOff
            show(error)
        }
    }

    /// 设置 lamp38 上电默认状态。
    func setPowerOnState(_ value: Int) async {
        guard let client, let capability = profile.powerOnState, capability.isValid(value) else { return }
        let previous = state.powerOnState
        state.powerOnState = value
        settingsRevision += 1
        let revision = settingsRevision
        beginOperation(message: String(localized: "正在设置上电状态…"))
        defer { endOperation() }
        do {
            try await client.setPowerOnState(value, profile: profile)
            guard revision == settingsRevision else { return }
            isConnected = true
            lastRefreshAt = Date()
            statusText = String(localized: "上电状态已更新")
        } catch {
            guard revision == settingsRevision else { return }
            state.powerOnState = previous
            show(error)
        }
    }

    /// 设置 lamp38 专注模式；未传入的参数沿用当前值。
    func setFocusMode(
        enabled: Bool? = nil,
        focusMinutes: Int? = nil,
        restMinutes: Int? = nil,
        recycleCount: Int? = nil
    ) async {
        guard let client, let capability = profile.focusMode else { return }
        let targetEnabled = enabled ?? state.focusModeEnabled ?? false
        let targetFocus = capability.normalizedFocusMinutes(focusMinutes ?? state.focusMinutes ?? 25)
        let targetRest = capability.normalizedRestMinutes(restMinutes ?? state.restMinutes ?? 5)
        let targetRecycle = capability.normalizedRecycleCount(recycleCount ?? state.focusRecycleCount ?? 4)
        let previousEnabled = state.focusModeEnabled
        let previousFocus = state.focusMinutes
        let previousRest = state.restMinutes
        let previousRecycle = state.focusRecycleCount
        state.focusModeEnabled = targetEnabled
        state.focusMinutes = targetFocus
        state.restMinutes = targetRest
        state.focusRecycleCount = targetRecycle
        settingsRevision += 1
        let revision = settingsRevision
        beginOperation(message: targetEnabled ? String(localized: "正在开启专注模式…") : String(localized: "正在设置专注模式…"))
        defer { endOperation() }
        do {
            try await client.setFocusMode(
                enabled: targetEnabled,
                focusMinutes: targetFocus,
                restMinutes: targetRest,
                recycleCount: targetRecycle,
                profile: profile
            )
            guard revision == settingsRevision else { return }
            isConnected = true
            lastRefreshAt = Date()
            statusText = targetEnabled ? String(localized: "专注模式已开启") : String(localized: "专注模式已关闭")
        } catch {
            guard revision == settingsRevision else { return }
            state.focusModeEnabled = previousEnabled
            state.focusMinutes = previousFocus
            state.restMinutes = previousRest
            state.focusRecycleCount = previousRecycle
            show(error)
        }
    }

    /// 设置 lamp22 断电记忆（vendor `save-state`）。
    func setSaveState(_ enabled: Bool) async {
        guard let client, profile.vendor?.saveStatePiid != nil else { return }
        let previous = state.saveStateEnabled
        state.saveStateEnabled = enabled
        settingsRevision += 1
        let revision = settingsRevision
        beginOperation(message: String(localized: "正在设置断电记忆…"))
        defer { endOperation() }
        do {
            try await client.setSaveState(enabled, profile: profile)
            guard revision == settingsRevision else { return }
            isConnected = true
            lastRefreshAt = Date()
            statusText = enabled ? String(localized: "已开启断电记忆") : String(localized: "已关闭断电记忆")
        } catch {
            guard revision == settingsRevision else { return }
            state.saveStateEnabled = previous
            show(error)
        }
    }

    /// 设置 lamp22 双击行为（使能 + 番茄钟/延时关灯模式）。
    func setDoubleClick(enabled: Bool? = nil, mode: Int? = nil) async {
        guard let client, let capability = profile.vendor?.doubleClick else { return }
        let targetEnabled = enabled ?? state.doubleClickEnabled ?? false
        let targetMode = mode ?? state.doubleClickMode ?? capability.pomodoroValue
        guard capability.isValidMode(targetMode) else { return }
        let previousEnabled = state.doubleClickEnabled
        let previousMode = state.doubleClickMode
        state.doubleClickEnabled = targetEnabled
        state.doubleClickMode = targetMode
        settingsRevision += 1
        let revision = settingsRevision
        beginOperation(message: String(localized: "正在设置双击行为…"))
        defer { endOperation() }
        do {
            try await client.setDoubleClick(enabled: targetEnabled, mode: targetMode, profile: profile)
            guard revision == settingsRevision else { return }
            isConnected = true
            lastRefreshAt = Date()
            statusText = String(localized: "双击行为已更新")
        } catch {
            guard revision == settingsRevision else { return }
            state.doubleClickEnabled = previousEnabled
            state.doubleClickMode = previousMode
            show(error)
        }
    }

    /// 设置 lamp22 设备端番茄钟；未传入的参数沿用当前值。
    func setPomodoro(enabled: Bool? = nil, workMinutes: Int? = nil, breakMinutes: Int? = nil) async {
        guard let client, let capability = profile.vendor?.pomodoro else { return }
        let targetEnabled = enabled ?? state.pomodoroEnabled ?? false
        let targetWork = capability.normalizedWorkMinutes(workMinutes ?? state.pomodoroWorkMinutes ?? 25)
        let targetBreak = capability.normalizedBreakMinutes(breakMinutes ?? state.pomodoroBreakMinutes ?? 5)
        let previousEnabled = state.pomodoroEnabled
        let previousWork = state.pomodoroWorkMinutes
        let previousBreak = state.pomodoroBreakMinutes
        state.pomodoroEnabled = targetEnabled
        state.pomodoroWorkMinutes = targetWork
        state.pomodoroBreakMinutes = targetBreak
        settingsRevision += 1
        let revision = settingsRevision
        beginOperation(message: targetEnabled ? String(localized: "正在开启番茄钟…") : String(localized: "正在设置番茄钟…"))
        defer { endOperation() }
        do {
            try await client.setPomodoro(
                enabled: targetEnabled,
                workMinutes: targetWork,
                breakMinutes: targetBreak,
                profile: profile
            )
            guard revision == settingsRevision else { return }
            isConnected = true
            lastRefreshAt = Date()
            statusText = targetEnabled ? String(localized: "番茄钟已开启") : String(localized: "番茄钟已关闭")
        } catch {
            guard revision == settingsRevision else { return }
            state.pomodoroEnabled = previousEnabled
            state.pomodoroWorkMinutes = previousWork
            state.pomodoroBreakMinutes = previousBreak
            show(error)
        }
    }

    /// 保存 lamp22 自定义模式（My Mode）的亮度与色温预设；未传入的参数沿用当前值。
    func setCustomMode(id: Int, brightness: Int? = nil, temperature: Int? = nil) async {
        guard let client, let capability = profile.vendor?.customModes.first(where: { $0.id == id }) else { return }
        let current = state.customModes?.first(where: { $0.id == id })
        let targetBrightness = capability.normalizedBrightness(brightness ?? current?.brightness ?? 50)
        let targetTemperature = capability.normalizedTemperature(temperature ?? current?.temperature ?? 4_000)
        let previousModes = state.customModes
        var modes = state.customModes ?? []
        if let index = modes.firstIndex(where: { $0.id == id }) {
            modes[index].brightness = targetBrightness
            modes[index].temperature = targetTemperature
        } else {
            modes.append(LightCustomModeState(id: id, brightness: targetBrightness, temperature: targetTemperature))
            modes.sort { $0.id < $1.id }
        }
        state.customModes = modes
        settingsRevision += 1
        let revision = settingsRevision
        beginOperation(message: String(localized: "正在保存自定义模式…"))
        defer { endOperation() }
        do {
            try await client.setCustomMode(brightness: targetBrightness, temperature: targetTemperature, capability: capability)
            guard revision == settingsRevision else { return }
            isConnected = true
            lastRefreshAt = Date()
            statusText = String(localized: "自定义模式 \(id) 已保存")
        } catch {
            guard revision == settingsRevision else { return }
            state.customModes = previousModes
            show(error)
        }
    }

    /// 执行设备端无参动作（当前用于验证 toggle），完成后刷新完整状态。
    func performDeviceAction(_ actionID: String) async {
        guard let client, let action = profile.actions.first(where: { $0.id == actionID }) else { return }
        beginOperation(message: String(localized: "正在执行设备动作…"))
        defer { endOperation() }
        do {
            try await client.performAction(action)
            await refresh()
            if isConnected {
                statusText = String(localized: "已执行设备动作：\(actionID)")
            }
        } catch {
            show(error)
        }
    }

    // MARK: - 后台静默同步

    /// 启动后台静默同步：周期性读取设备状态，让菜单栏图标与面板能反映物理按键或米家 App 的改动。
    private func startBackgroundSync() {
        guard backgroundSyncTask == nil else { return }
        backgroundSyncTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let interval = self.nextBackgroundSyncInterval()
                try? await Task.sleep(for: .seconds(interval))
                guard !Task.isCancelled else { return }
                await self.performBackgroundSync()
            }
        }
    }

    /// 停止后台静默同步（应用退出时调用）。
    func stopBackgroundSync() {
        backgroundSyncTask?.cancel()
        backgroundSyncTask = nil
    }

    /// 正常 5 秒一次；连续失败后逐步退避，避免设备不可达时持续刷请求。
    private func nextBackgroundSyncInterval() -> TimeInterval {
        guard isConfigured, client != nil else { return 15 }
        switch consecutiveSyncFailures {
        case 0:
            return 5
        case 1..<3:
            return 15
        default:
            return 30
        }
    }

    /// 静默同步状态：不改状态栏文案、不进入忙碌态、单次失败不标记离线，且避让用户本地操作。
    private func performBackgroundSync() async {
        guard isConfigured, let client, !isWorking else { return }
        guard Date().timeIntervalSince(lastLocalControlAt) >= 1.5 else { return }

        let brightnessRev = brightnessRevision
        let temperatureRev = temperatureRevision
        let delayRev = delayRevision
        let settingsRev = settingsRevision
        let profile = profile
        do {
            let fresh = try await client.getState(profile: profile)
            // 请求期间用户可能已经开始本地操作，或设备配置已切换，此时丢弃本次同步结果。
            guard self.client === client,
                  !isWorking,
                  self.profile == profile,
                  brightnessRev == brightnessRevision,
                  temperatureRev == temperatureRevision,
                  delayRev == delayRevision,
                  settingsRev == settingsRevision,
                  Date().timeIntervalSince(lastLocalControlAt) >= 1.5 else { return }
            consecutiveSyncFailures = 0
            var merged = fresh
            merged.preserveMissingCapabilities(from: state)
            if merged != state {
                state = merged
                syncDelayRefreshTask()
            }
            syncDelayReminder()
            recordUsageSample()
            if !isConnected {
                isConnected = true
            }
        } catch is CancellationError {
            return
        } catch {
            consecutiveSyncFailures += 1
            logger.debug("⚠️ [LightStore] 后台静默同步失败（连续第 \(self.consecutiveSyncFailures) 次）: \(error.localizedDescription)")
            if consecutiveSyncFailures == 3 {
                triggerAutoDiscoveryIfNeeded()
            }
        }
    }

    // MARK: - IP 自动发现与更新

    /// 在局域网内自动查找当前台灯并更新保存的 IP；返回是否恢复连接。
    /// `silent` 为 true 时用于后台自动触发，不显示忙碌状态、失败不覆盖状态栏文案。
    @discardableResult
    func discoverAndUpdateHost(silent: Bool = false) async -> Bool {
        guard isConfigured, !isDiscovering else { return false }
        let token = tokenHex
        let expectedModel = model
        let previousHost = host
        isDiscovering = true
        defer { isDiscovering = false }
        if !silent {
            beginOperation(message: String(localized: "正在查找台灯…"))
        }
        defer {
            if !silent {
                endOperation()
            }
        }

        logger.info("🔎 [LightStore] 开始在局域网内查找台灯 (原 IP=\(previousHost))")
        let foundHost = await MiIODeviceDiscovery.findLamp(
            tokenHex: token,
            expectedModel: expectedModel.isEmpty ? nil : expectedModel
        )
        // 查找期间用户可能修改/清空了配置，避免用旧配置覆盖新状态。
        guard isConfigured, tokenHex == token, host == previousHost else {
            logger.info("ℹ️ [LightStore] 查找期间配置已变化，忽略本次发现结果")
            return false
        }
        guard let foundHost else {
            if !silent {
                statusText = String(localized: "未找到台灯，请检查同一局域网或重新扫码")
                isConnected = false
            }
            logger.warning("⚠️ [LightStore] 自动发现未找到台灯")
            return false
        }

        do {
            if foundHost != previousHost {
                try applyConfiguration(
                    host: foundHost,
                    token: token,
                    model: expectedModel.isEmpty ? nil : expectedModel,
                    dismissConfiguration: false
                )
                logger.info("✅ [LightStore] 自动发现并更新台灯 IP: \(previousHost) -> \(foundHost)")
            }
            consecutiveSyncFailures = 0
            await refresh()
            if isConnected {
                statusText = foundHost == previousHost
                    ? String(localized: "已找到台灯，连接正常")
                    : String(localized: "已找到台灯，IP 已更新为 \(foundHost)")
                return true
            }
            return false
        } catch {
            logger.error("❌ [LightStore] 自动发现后更新配置失败: \(error.localizedDescription)")
            if !silent {
                show(error)
            }
            return false
        }
    }

    /// 后台同步连续失败达到阈值时，限频自动尝试一次局域网发现。
    private func triggerAutoDiscoveryIfNeeded() {
        guard isConfigured, !isDiscovering, !isWorking else { return }
        guard Date().timeIntervalSince(lastAutoDiscoveryAt) >= 60 else { return }
        lastAutoDiscoveryAt = Date()
        Task { [weak self] in
            _ = await self?.discoverAndUpdateHost(silent: true)
        }
    }

    /// 移除当前台灯设备配置
    func removeLightDevice() {
        cancelCloudQRLogin(silent: true)
        cancelPendingControlTasks()
        stopDelayRefreshTask()
        resetDelayReminder()
        consecutiveSyncFailures = 0
        lastAutoDiscoveryAt = .distantPast
        host = ""
        tokenHex = ""
        model = ""
        UserDefaults.standard.removeObject(forKey: "deviceHost")
        LocalConfigStore.deleteToken()
        LocalConfigStore.deleteDeviceModel()
        client = nil
        isConnected = false
        isWorking = false
        activeOperations = 0
        lastRefreshAt = .distantPast
        state = LightState()
        resetResolvedProfile()
        statusText = String(localized: "未配置")
        logger.info("🗑️ [LightStore] 已移除台灯设备配置")
    }

    private func cancelPendingControlTasks() {
        brightnessTask?.cancel()
        brightnessTask = nil
        temperatureTask?.cancel()
        temperatureTask = nil
        modeTask?.cancel()
        modeTask = nil
    }

    /// 完成二维码展示、授权轮询与挂灯及温湿度计设备筛选。
    private func performCloudQRLogin(generation: Int) async {
        let cloudClient = XiaomiCloudClient()
        activeCloudClient = cloudClient
        defer {
            Task { await cloudClient.invalidate() }
            if generation == cloudLoginGeneration {
                activeCloudClient = nil
                isCloudLoginActive = false
                isWaitingExternalBrowserLogin = false
                cloudLoginTask = nil
            }
        }
        do {
            let challenge = try await cloudClient.requestChallenge()
            guard generation == cloudLoginGeneration else { return }
            qrImageData = challenge.imageData
            qrLoginURL = challenge.loginURL
            cloudLoginStatus = String(localized: "等待扫码确认…")

            let cloudSession = try await cloudClient.waitForAuthorization(challenge)
            guard generation == cloudLoginGeneration else { return }
            // 二维码已完成授权，清掉二维码并进入读取设备阶段。
            qrImageData = nil
            cloudLoginStatus = String(localized: "授权成功，正在读取设备…")

            let devices = try await cloudClient.fetchDevices(using: cloudSession)
            guard generation == cloudLoginGeneration else { return }

            // 不再限定两个内置型号：按米家灯具命名约定筛选候选，添加时再解析 MIoT 规格适配。
            let lightBars = devices.filter {
                $0.isLight
                    && Data(hexString: $0.token)?.count == 16
            }
            let reachableLights = lightBars.filter { !$0.localIP.isEmpty }
            let discoveredLights = reachableLights.isEmpty ? lightBars : reachableLights

            // 同步检查米家账号下的温湿度计并提取其 BeaconKey
            let thermometers = devices.filter { $0.isThermometer }
            var records: [CloudThermometerRecord] = []
            if !thermometers.isEmpty {
                logger.info("☁️ 云端共发现 \(thermometers.count) 个温湿度计相关设备，开始逐一查询 BeaconKey...")
                for thermometer in thermometers {
                    try Task.checkCancellation()
                    logger.info("  -> 扫描到温湿度计: [\(thermometer.name, privacy: .public)] (did: \(thermometer.did), model: \(thermometer.model, privacy: .public), MAC: \(thermometer.mac ?? "未提供", privacy: .public))")
                    do {
                        if let beaconKey = try await cloudClient.fetchBeaconKey(did: thermometer.did, using: cloudSession),
                           !beaconKey.isEmpty {
                            logger.info("  ✅ 成功获取 [\(thermometer.name, privacy: .public)] 的 BeaconKey")
                            records.append(CloudThermometerRecord(
                                did: thermometer.did,
                                name: thermometer.name,
                                model: thermometer.model,
                                mac: thermometer.mac,
                                bindKey: beaconKey
                            ))
                        }
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        logger.warning("  ⚠️ 获取温湿度计 [\(thermometer.name, privacy: .public)] BeaconKey 失败：\(error.localizedDescription, privacy: .public)")
                    }
                }
            }

            guard generation == cloudLoginGeneration else { return }
            guard !discoveredLights.isEmpty || !records.isEmpty else {
                throw XiaomiCloudError.deviceNotFound
            }

            qrImageData = nil
            qrLoginURL = nil
            cloudDevices = discoveredLights
            if !records.isEmpty {
                scannedCloudThermometers = records
                LocalConfigStore.saveCachedCloudThermometers(records)
                onCloudThermometersDiscovered?(records)
            }
            cloudLoginStatus = String(localized: "已获取到设备列表，请选择要添加的设备")
        } catch {
            guard generation == cloudLoginGeneration else { return }
            qrImageData = nil
            qrLoginURL = nil
            cloudLoginStatus = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    /// 记录一个正在执行的设备操作。
    private func beginOperation(message: String) {
        lastLocalControlAt = Date()
        activeOperations += 1
        isWorking = true
        statusText = message
    }

    /// 结束一个设备操作，并维护准确的忙碌状态。
    private func endOperation() {
        activeOperations = max(0, activeOperations - 1)
        isWorking = activeOperations > 0
    }

    /// 将底层错误转换为菜单中的连接状态。
    private func show(_ error: Error) {
        isConnected = false
        statusText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}
