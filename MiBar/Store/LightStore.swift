import Foundation
import Observation
import os.log

private nonisolated let logger = Logger(subsystem: "MiBar", category: "LightStore")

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
    /// 台灯唯一标识（对应 LampConfiguration.id）。
    let lampID: UUID
    let createdAt: Date
    /// 用户自定义台灯名称；为空时回退到型号名称。
    var name: String
    /// 米家云端设备 ID（如有），仅用于识别来源，不参与控制。
    var did: String?
    var host: String
    var tokenHex: String
    var model: String
    var state = LightState()
    var statusText = String(localized: "尚未连接")
    var isConnected = false
    var isWorking = false
    var isEditingConfiguration: Bool
    private(set) var isDiscovering = false
    /// 动态解析得到的型号能力描述（内置型号为 nil）。
    private var resolvedProfile: LightProfile?
    /// 型号规格解析失败时的提示文案；成功或内置型号时为 nil。
    private(set) var profileResolutionNotice: String?
    /// 配置或 Token 变更时回调给 LampManager 统一持久化。
    var onPersist: (@MainActor (LampConfiguration, String) -> Void)?

    /// 是否已配置挂灯
    var isLightConfigured: Bool {
        isConfigured
    }

    private var client: MiIOClient?
    private var hasStarted = false
    private var lastRefreshAt = Date.distantPast
    private var activeOperations = 0
    private var brightnessTask: Task<Void, Never>?
    private var temperatureTask: Task<Void, Never>?
    private var modeTask: Task<Void, Never>?
    private var delayOperationTask: Task<Void, Never>?
    private var delayRefreshTask: Task<Void, Never>?
    private var backgroundSyncTask: Task<Void, Never>?
    /// 配置变更代数：客户端创建/清空时递增，用于丢弃旧配置的在途响应。
    private var configurationRevision: UInt64 = 0
    /// 统一状态抓取守卫：静默刷新、手动刷新与后台同步同一时间只允许一个请求。
    private var stateFetchSequence: UInt64 = 0
    private var activeStateFetchToken: UInt64?
    private var consecutiveSyncFailures = 0
    private var lastLocalControlAt = Date.distantPast
    private var lastAutoDiscoveryAt = Date.distantPast
    private var brightnessRevision = 0
    private var temperatureRevision = 0
    private var delayRevision = 0
    private var settingsRevision = 0
    /// 最近一次已预约的延时提醒剩余分钟数，避免重复预约同一条提醒。
    private var scheduledDelayReminderRemain: Int?

    /// 由 LampManager 使用持久化配置与独立 Token 创建单灯控制器。
    init(lamp: LampConfiguration, token: String) {
        let savedHost = lamp.host.trimmingCharacters(in: .whitespacesAndNewlines)
        let savedToken = token.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let hasValidSavedConfiguration = !savedHost.isEmpty
            && savedHost.isValidIPv4Address
            && Self.isValidToken(savedToken)
        lampID = lamp.id
        createdAt = lamp.createdAt
        name = lamp.name
        did = lamp.did
        host = savedHost
        tokenHex = savedToken
        model = lamp.model
        isEditingConfiguration = !hasValidSavedConfiguration
        logger.info("🚀 [LightStore] 初始化台灯 \(lamp.id.uuidString, privacy: .public): IP='\(savedHost, privacy: .public)', Token已读取=\(!savedToken.isEmpty), 型号='\(self.model, privacy: .public)', 已配置=\(hasValidSavedConfiguration)")
        if hasValidSavedConfiguration {
            do {
                client = try MiIOClient(host: savedHost, tokenHex: savedToken)
                logger.info("✅ [LightStore] 成功创建 MiIOClient: IP=\(savedHost, privacy: .public)")
            } catch {
                logger.error("❌ [LightStore] 创建 MiIOClient 失败: \(error.localizedDescription)")
            }
        }
    }

    /// 当前台灯的持久化配置快照（不包含 Token）。
    var configuration: LampConfiguration {
        LampConfiguration(
            id: lampID,
            name: name,
            host: host,
            model: model,
            did: did,
            createdAt: createdAt
        )
    }

    /// 展示名称：优先用户自定义名称，否则按型号展示。
    var displayName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        return LightHardwareModel.displayName(for: model)
    }

    /// 更新自定义名称并持久化。
    func updateName(_ newName: String) {
        name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        persistConfiguration()
    }

    /// 把当前配置与 Token 交给管理器持久化。
    private func persistConfiguration() {
        onPersist?(configuration, tokenHex)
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
        await refresh(silent: true)
    }

    /// 打开面板或从睡眠唤醒时按节流间隔自动刷新一次状态。
    /// 默认静默：不切换 isWorking、不显示 spinner / “同步中”，避免网络正常时的一闪。
    func refreshIfNeeded(minInterval: TimeInterval = 3, silent: Bool = true) async {
        guard isConfigured, client != nil, !isWorking, activeStateFetchToken == nil else { return }
        guard Date().timeIntervalSince(lastRefreshAt) >= minInterval else { return }
        await refresh(silent: silent)
    }

    /// 校验并保存 IP/token，随后立即验证连接。返回是否保存成功。
    @discardableResult
    func saveConfiguration() async -> Bool {
        logger.info("💾 [LightStore] 正在保存配置: host='\(self.host)', token长度=\(self.tokenHex.count)")
        do {
            try applyConfiguration(host: host, token: tokenHex, dismissConfiguration: false)
            await refresh(silent: true)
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
            invalidateStateFetchState()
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
            persistConfiguration()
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
        let targetModel: String
        if let rawModel {
            targetModel = rawModel.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        } else if previousHost != normalizedHost {
            targetModel = ""
        } else {
            targetModel = model
        }

        let newClient = try MiIOClient(host: normalizedHost, tokenHex: normalizedToken)
        invalidateStateFetchState()
        host = normalizedHost
        tokenHex = normalizedToken
        model = targetModel
        if model != previousModel {
            resetResolvedProfile()
        }
        client = newClient
        consecutiveSyncFailures = 0
        lastAutoDiscoveryAt = .distantPast
        if dismissConfiguration {
            isEditingConfiguration = false
        }
        persistConfiguration()
        logger.info("✅ [LightStore] 成功写入新配置到本地存储: host=\(normalizedHost), model=\(self.model)")
    }

    /// 删除本机保存的 IP/token，方便重新扫码或手工配置。
    func clearConfiguration() {
        logger.info("🗑️ [LightStore] 正在清除本机配置...")
        invalidateStateFetchState()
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
        lastRefreshAt = .distantPast
        persistConfiguration()
        statusText = String(localized: "已删除本机配置")
        logger.info("✅ [LightStore] 已成功清除本地配置")
    }

    // MARK: - 状态抓取并发守卫

    /// 开始一次统一的状态抓取（手动/静默刷新或后台同步）；已有请求进行中时返回 nil。
    private func beginStateFetch() -> UInt64? {
        guard activeStateFetchToken == nil else { return nil }
        stateFetchSequence &+= 1
        activeStateFetchToken = stateFetchSequence
        return stateFetchSequence
    }

    /// 请求是否仍属于当前配置与当前客户端；配置切换后旧请求的结果必须丢弃。
    private func isStateFetchCurrent(_ token: UInt64, client: MiIOClient, revision: UInt64) -> Bool {
        activeStateFetchToken == token
            && configurationRevision == revision
            && self.client === client
    }

    private func endStateFetch(_ token: UInt64) {
        guard activeStateFetchToken == token else { return }
        activeStateFetchToken = nil
    }

    /// 配置/客户端变更时使在途状态请求失效，并清空旧的忙碌操作计数。
    private func invalidateStateFetchState() {
        configurationRevision &+= 1
        stateFetchSequence &+= 1
        activeStateFetchToken = nil
        activeOperations = 0
        isWorking = false
    }

    /// 从台灯刷新电源、亮度和色温状态，首次连接时自动识别型号。
    /// - Parameter silent: 为 true 时完全不进入忙碌态，只更新状态数据并去重；用于打开面板、切换台灯与自动刷新。手动刷新仍显示忙碌态。
    func refresh(silent: Bool = false) async {
        guard let client else {
            isEditingConfiguration = true
            statusText = String(localized: "请先填写设备配置")
            logger.warning("⚠️ [LightStore] 尝试刷新但客户端未初始化 (client == nil)")
            return
        }
        let revision = configurationRevision
        guard let token = beginStateFetch() else { return }
        lastRefreshAt = Date()
        logger.info("🔄 [LightStore] 开始刷新台灯状态...")
        if !silent {
            beginOperation(message: String(localized: "正在连接…"))
        }
        defer {
            if isStateFetchCurrent(token, client: client, revision: revision) {
                if !silent { endOperation() }
                endStateFetch(token)
            }
        }
        // 首次连接先识别型号，动态型号再解析规格，确保后续读取使用正确的 siid/piid 与能力。
        if model.isEmpty {
            await detectModelIfNeeded(using: client, revision: revision)
            guard isStateFetchCurrent(token, client: client, revision: revision) else { return }
        }
        if !model.isEmpty,
           !LightHardwareModel.isBuiltInModel(model),
           resolvedProfile == nil,
           MiIOSpecCache.shared.cachedProfile(for: model) == nil {
            await ensureProfileResolved(forceRefresh: false)
            guard isStateFetchCurrent(token, client: client, revision: revision) else { return }
        }
        do {
            let requestedProfile = profile
            let hasKnownModel = !model.isEmpty
            var fresh = try await client.getState(profile: requestedProfile)
            // 等待期间用户可能清空/切换了配置，旧客户端的响应不得复活旧状态。
            guard isStateFetchCurrent(token, client: client, revision: revision) else { return }
            // 型号已知时保留瞬时读取失败的可选能力字段，避免设置项闪烁消失。
            if hasKnownModel, profile == requestedProfile {
                fresh.preserveMissingCapabilities(from: state)
            }
            // 预设场景没有设备端 mode 属性，按实际亮度/色温反查命中的场景，外部调整后自动取消高亮。
            if requestedProfile.usesPresetScenes {
                fresh.mode = requestedProfile.presetSceneID(
                    brightness: fresh.brightness,
                    colorTemperature: fresh.colorTemperature
                )
            }
            state = fresh
            consecutiveSyncFailures = 0
            isConnected = true
            statusText = String(localized: "已通过局域网连接")
            logger.info("✅ [LightStore] 台灯连接成功并已同步状态")
            syncDelayRefreshTask()
            syncDelayReminder()
            recordUsageSample()
        } catch is CancellationError {
            return
        } catch {
            guard isStateFetchCurrent(token, client: client, revision: revision) else { return }
            logger.error("❌ [LightStore] 刷新台灯失败: \(error.localizedDescription)")
            consecutiveSyncFailures = max(consecutiveSyncFailures, 3)
            show(error)
        }
    }

    /// 型号未知时通过 `miIO.info` 读取并保存，失败不影响正常控制。
    private func detectModelIfNeeded(using client: MiIOClient, revision: UInt64) async {
        do {
            let info = try await client.getDeviceInfo()
            // 等待期间用户可能已切换设备，避免把旧台灯型号写入新配置。
            guard self.client === client, configurationRevision == revision else { return }
            let detected = info.model?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
            guard !detected.isEmpty else { return }
            if model != detected {
                resetResolvedProfile()
            }
            model = detected
            persistConfiguration()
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
            await refresh(silent: true)
        }
    }

    /// 切换台灯电源，并只在设备确认后更新界面状态。
    func setPower(_ isOn: Bool) async {
        guard let client else { return }
        markLocalControl()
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
        if profile.usesPresetScenes {
            state.mode = nil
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
        if profile.usesPresetScenes {
            state.mode = nil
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

    /// 切换场景：官方模式写入设备 mode 属性并回读实际亮度/色温；内置预设场景则通过开灯 + 亮度 + 色温模拟。
    func selectMode(_ value: Int) {
        guard let option = profile.sceneOptions.first(where: { $0.id == value }) else { return }
        if let brightness = option.presetBrightness, let colorTemperature = option.presetColorTemperature {
            selectPresetScene(option, brightness: brightness, colorTemperature: colorTemperature)
            return
        }
        guard profile.supportsModes else { return }
        cancelPendingControlTasks()
        brightnessRevision += 1
        temperatureRevision += 1
        let expectedBrightnessRev = brightnessRevision
        let expectedTempRev = temperatureRevision
        let needsPowerOn = !state.isOn
        let previousMode = state.mode
        let previousPower = state.isOn
        let title = option.title
        state.mode = value
        state.isOn = true

        modeTask = Task { [weak self] in
            guard let self, let client = self.client else { return }
            self.markLocalControl()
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

    /// 应用内置预设场景：必要时先开灯，再依次写入亮度与色温；失败时回滚本地状态。
    private func selectPresetScene(_ option: LightModeOption, brightness: Int, colorTemperature: Int) {
        cancelPendingControlTasks()
        brightnessRevision += 1
        temperatureRevision += 1
        let expectedBrightnessRev = brightnessRevision
        let expectedTempRev = temperatureRevision
        let needsPowerOn = !state.isOn
        let previousMode = state.mode
        let previousPower = state.isOn
        let previousBrightness = state.brightness
        let previousTemperature = state.colorTemperature
        let range = colorTemperatureRange
        let targetBrightness = min(max(brightness, 1), 100)
        let targetTemperature = min(max(colorTemperature, range.lowerBound), range.upperBound)
        state.mode = option.id
        state.isOn = true
        state.brightness = targetBrightness
        state.colorTemperature = targetTemperature

        modeTask = Task { [weak self] in
            guard let self, let client = self.client else { return }
            self.markLocalControl()
            var didTurnOn = false
            do {
                if needsPowerOn {
                    try await client.setPower(true, profile: self.profile)
                    didTurnOn = true
                }
                try await client.setBrightness(targetBrightness, profile: self.profile, resetMode: false)
                try await client.setColorTemperature(targetTemperature, profile: self.profile, resetMode: false)
                guard !Task.isCancelled,
                      expectedBrightnessRev == self.brightnessRevision,
                      expectedTempRev == self.temperatureRevision else { return }
                self.isConnected = true
                self.lastRefreshAt = Date()
                self.statusText = option.title
                self.recordUsageSample()
            } catch is CancellationError {
                return
            } catch {
                guard expectedBrightnessRev == self.brightnessRevision,
                      expectedTempRev == self.temperatureRevision else { return }
                self.state.mode = previousMode
                self.state.isOn = didTurnOn ? true : previousPower
                self.state.brightness = previousBrightness
                self.state.colorTemperature = previousTemperature
                self.show(error)
            }
        }
    }

    // MARK: - 分组命令（立即写入并返回是否成功）

    /// 立即写入亮度（供分组控制使用），失败时回滚本地状态。
    @discardableResult
    func applyBrightness(_ value: Int) async -> Bool {
        let clamped = min(max(value, 1), 100)
        let resetsMode = shouldResetModeForManualAdjustment
        let previousBrightness = state.brightness
        let previousMode = state.mode
        state.brightness = clamped
        if resetsMode, let freeMode = profile.freeModeValue {
            state.mode = freeMode
        }
        if profile.usesPresetScenes {
            state.mode = nil
        }
        guard let client else {
            state.brightness = previousBrightness
            state.mode = previousMode
            return false
        }
        markLocalControl()
        do {
            try await client.setBrightness(clamped, profile: profile, resetMode: resetsMode)
            isConnected = true
            lastRefreshAt = Date()
            statusText = String(localized: "亮度 \(clamped)%")
            return true
        } catch {
            state.brightness = previousBrightness
            state.mode = previousMode
            show(error)
            return false
        }
    }

    /// 立即写入色温（供分组控制使用），按当前型号范围钳制并在失败时回滚。
    @discardableResult
    func applyColorTemperature(_ value: Int) async -> Bool {
        let range = colorTemperatureRange
        let clamped = min(max(value, range.lowerBound), range.upperBound)
        let resetsMode = shouldResetModeForManualAdjustment
        let previousTemperature = state.colorTemperature
        let previousMode = state.mode
        state.colorTemperature = clamped
        if resetsMode, let freeMode = profile.freeModeValue {
            state.mode = freeMode
        }
        if profile.usesPresetScenes {
            state.mode = nil
        }
        guard let client else {
            state.colorTemperature = previousTemperature
            state.mode = previousMode
            return false
        }
        markLocalControl()
        do {
            try await client.setColorTemperature(clamped, profile: profile, resetMode: resetsMode)
            isConnected = true
            lastRefreshAt = Date()
            statusText = String(localized: "色温 \(clamped)K")
            return true
        } catch {
            state.colorTemperature = previousTemperature
            state.mode = previousMode
            show(error)
            return false
        }
    }

    /// 立即切换场景（供分组控制使用）：官方模式写入 mode 属性，内置预设场景写入开灯 + 亮度 + 色温；失败时回滚。
    @discardableResult
    func applyMode(_ value: Int) async -> Bool {
        guard let client else { return false }
        guard let option = profile.sceneOptions.first(where: { $0.id == value }) else { return false }
        if let brightness = option.presetBrightness, let colorTemperature = option.presetColorTemperature {
            return await applyPresetScene(option, brightness: brightness, colorTemperature: colorTemperature, client: client)
        }
        guard profile.supportsModes else { return false }
        let previousMode = state.mode
        let previousPower = state.isOn
        let needsPowerOn = !state.isOn
        state.mode = value
        state.isOn = true
        markLocalControl()
        var didTurnOn = false
        do {
            if needsPowerOn {
                try await client.setPower(true, profile: profile)
                didTurnOn = true
            }
            try await client.setMode(value, profile: profile)
            isConnected = true
            lastRefreshAt = Date()
            return true
        } catch {
            state.mode = previousMode
            state.isOn = didTurnOn ? true : previousPower
            show(error)
            return false
        }
    }

    /// 立即应用内置预设场景（供分组控制使用），失败时回滚本地状态。
    private func applyPresetScene(
        _ option: LightModeOption,
        brightness: Int,
        colorTemperature: Int,
        client: MiIOClient
    ) async -> Bool {
        let range = colorTemperatureRange
        let targetBrightness = min(max(brightness, 1), 100)
        let targetTemperature = min(max(colorTemperature, range.lowerBound), range.upperBound)
        let previousMode = state.mode
        let previousPower = state.isOn
        let previousBrightness = state.brightness
        let previousTemperature = state.colorTemperature
        let needsPowerOn = !state.isOn
        state.mode = option.id
        state.isOn = true
        state.brightness = targetBrightness
        state.colorTemperature = targetTemperature
        markLocalControl()
        var didTurnOn = false
        do {
            if needsPowerOn {
                try await client.setPower(true, profile: profile)
                didTurnOn = true
            }
            try await client.setBrightness(targetBrightness, profile: profile, resetMode: false)
            try await client.setColorTemperature(targetTemperature, profile: profile, resetMode: false)
            isConnected = true
            lastRefreshAt = Date()
            statusText = option.title
            return true
        } catch {
            state.mode = previousMode
            state.isOn = didTurnOn ? true : previousPower
            state.brightness = previousBrightness
            state.colorTemperature = previousTemperature
            show(error)
            return false
        }
    }

    /// 立即应用指定亮度与色温（供专注模式等本地场景联动使用），失败时回滚本地状态。
    @discardableResult
    func applyLighting(brightness: Int, colorTemperature: Int) async -> Bool {
        let clampedBrightness = min(max(brightness, 1), 100)
        let range = colorTemperatureRange
        let clampedTemperature = min(max(colorTemperature, range.lowerBound), range.upperBound)
        let resetsMode = shouldResetModeForManualAdjustment
        let previousBrightness = state.brightness
        let previousTemperature = state.colorTemperature
        let previousMode = state.mode
        let previousPower = state.isOn
        let needsPowerOn = !state.isOn
        cancelPendingControlTasks()
        brightnessRevision += 1
        temperatureRevision += 1
        state.isOn = true
        state.brightness = clampedBrightness
        state.colorTemperature = clampedTemperature
        if resetsMode, let freeMode = profile.freeModeValue {
            state.mode = freeMode
        }
        if profile.usesPresetScenes {
            state.mode = profile.presetSceneID(
                brightness: clampedBrightness,
                colorTemperature: clampedTemperature
            )
        }
        guard let client else {
            state.isOn = previousPower
            state.brightness = previousBrightness
            state.colorTemperature = previousTemperature
            state.mode = previousMode
            return false
        }
        markLocalControl()
        var didTurnOn = false
        do {
            if needsPowerOn {
                try await client.setPower(true, profile: profile)
                didTurnOn = true
            }
            try await client.setBrightness(clampedBrightness, profile: profile, resetMode: resetsMode)
            try await client.setColorTemperature(clampedTemperature, profile: profile, resetMode: false)
            isConnected = true
            lastRefreshAt = Date()
            statusText = String(localized: "灯光已调整")
            return true
        } catch {
            state.isOn = didTurnOn ? true : previousPower
            state.brightness = previousBrightness
            state.colorTemperature = previousTemperature
            state.mode = previousMode
            show(error)
            return false
        }
    }

    /// 将最终亮度写入设备，并阻止旧任务覆盖新状态。
    /// 滑块防抖提交不进入全局忙碌态，避免拖动时状态胶囊闪“同步中”。
    private func commitBrightness(_ value: Int, revision: Int, resetMode: Bool) async {
        guard revision == brightnessRevision, let client else { return }
        lastLocalControlAt = Date()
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
    /// 滑块防抖提交不进入全局忙碌态，避免拖动时状态胶囊闪“同步中”。
    private func commitColorTemperature(_ value: Int, revision: Int, resetMode: Bool) async {
        guard revision == temperatureRevision, let client else { return }
        lastLocalControlAt = Date()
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
        await enqueueDelayOperation { [weak self, weak client] in
            guard let self, let client, revision == self.delayRevision else { return }
            await self.performSetDelayOff(client: client, minutes: clamped, revision: revision)
        }
    }

    /// 取消延时关灯。
    func cancelDelayOff() async {
        guard let client, profile.supportsDelayOff else { return }
        delayRevision += 1
        let revision = delayRevision
        await enqueueDelayOperation { [weak self, weak client] in
            guard let self, let client, revision == self.delayRevision else { return }
            await self.performCancelDelayOff(client: client, revision: revision)
        }
    }

    /// 按调用顺序串行执行延时指令；前一条失败或已过期不阻塞后续指令，避免设备端旧请求晚到覆盖新意图。
    private func enqueueDelayOperation(_ operation: @escaping @MainActor () async -> Void) async {
        let previous = delayOperationTask
        let task = Task { @MainActor in
            _ = await previous?.value
            await operation()
        }
        delayOperationTask = task
        await task.value
    }

    private func performSetDelayOff(client: MiIOClient, minutes: Int, revision: Int) async {
        guard revision == delayRevision, profile.supportsDelayOff, state.isOn else { return }
        markLocalControl()
        do {
            try await client.setDelayOff(minutes: minutes, profile: profile)
            guard revision == delayRevision else { return }
            state.delayEnabled = true
            state.delayMinutes = minutes
            state.delayRemainMinutes = minutes
            isConnected = true
            lastRefreshAt = Date()
            statusText = String(localized: "\(minutes) 分钟后关灯")
            syncDelayRefreshTask()
            syncDelayReminder()
        } catch {
            guard revision == delayRevision else { return }
            show(error)
        }
    }

    private func performCancelDelayOff(client: MiIOClient, revision: Int) async {
        guard revision == delayRevision, profile.supportsDelayOff else { return }
        markLocalControl()
        do {
            // 旧版 cron_del 的“无定时任务”拒绝已在客户端内按幂等成功处理，这里照常清除本地延时状态。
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
            switch DelayOffReminderPolicy.pollDecision(wasEnabled: wasEnabled, isEnabled: status.enabled) {
            case .stopAndRefresh:
                // 倒计时结束设备已自动关灯：立即停止轮询，再异步刷新完整状态。
                stopDelayRefreshTask()
                Task { [weak self] in
                    await self?.refresh(silent: true)
                }
            case .stop:
                stopDelayRefreshTask()
            case .keepPolling:
                break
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
            LightNotificationCenter.shared.scheduleDelayOffReminder(lampID: lampID, remainingMinutes: state.delayRemainMinutes)
        } else {
            resetDelayReminder()
        }
    }

    /// 撤销延时提醒并清空本地预约记录。
    private func resetDelayReminder() {
        scheduledDelayReminderRemain = nil
        LightNotificationCenter.shared.cancelDelayOffReminder(lampID: lampID)
    }

    /// 当前模式名称（用于使用统计）；未读取到模式时返回 nil。
    private var currentModeTitle: String? {
        guard let mode = state.mode else { return nil }
        return profile.sceneOptions.first(where: { $0.id == mode })?.title ?? String(localized: "模式 \(mode)")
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
        markLocalControl()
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
        markLocalControl()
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
        markLocalControl()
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
        markLocalControl()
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
        markLocalControl()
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
        markLocalControl()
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
        markLocalControl()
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
        markLocalControl()
        do {
            try await client.performAction(action)
            await refresh(silent: true)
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

    /// 默认 5 秒一次，可在“菜单栏与外观”中调整；失败后逐步退避，避免设备不可达时持续刷请求。
    private func nextBackgroundSyncInterval() -> TimeInterval {
        guard isConfigured, client != nil else { return 15 }
        let base = AppPreferencesStore.shared.backgroundSyncInterval.seconds
        switch consecutiveSyncFailures {
        case 0:
            return base
        case 1..<3:
            return min(base * 3, 30)
        default:
            return 30
        }
    }

    /// 静默同步状态：不改状态栏文案、不进入忙碌态、单次失败不标记离线，且避让用户本地操作。
    private func performBackgroundSync() async {
        guard isConfigured, let client, !isWorking else { return }
        guard Date().timeIntervalSince(lastLocalControlAt) >= 1.5 else { return }
        let revision = configurationRevision
        guard let token = beginStateFetch() else { return }
        defer { endStateFetch(token) }

        let brightnessRev = brightnessRevision
        let temperatureRev = temperatureRevision
        let delayRev = delayRevision
        let settingsRev = settingsRevision
        let profile = profile
        do {
            let fresh = try await client.getState(profile: profile)
            // 请求期间用户可能已经开始本地操作，或设备配置已切换，此时丢弃本次同步结果。
            guard isStateFetchCurrent(token, client: client, revision: revision),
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
            guard isStateFetchCurrent(token, client: client, revision: revision) else { return }
            consecutiveSyncFailures += 1
            logger.debug("⚠️ [LightStore] 后台静默同步失败（连续第 \(self.consecutiveSyncFailures) 次）: \(error.localizedDescription)")
            // 第 3 次及以后均按 60 秒节流重试自动发现，避免一次失败后永不恢复。
            if consecutiveSyncFailures >= 3 {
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
            await refresh(silent: true)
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
        invalidateStateFetchState()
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
        lastRefreshAt = .distantPast
        state = LightState()
        resetResolvedProfile()
        statusText = String(localized: "未配置")
        persistConfiguration()
        logger.info("🗑️ [LightStore] 已移除台灯设备配置")
    }

    private func cancelPendingControlTasks() {
        brightnessTask?.cancel()
        brightnessTask = nil
        temperatureTask?.cancel()
        temperatureTask = nil
        modeTask?.cancel()
        modeTask = nil
        delayRevision += 1
        delayOperationTask?.cancel()
        delayOperationTask = nil
    }

    /// 只更新本地操作时间，阻止后台同步覆盖；不进入 UI 忙碌态。
    private func markLocalControl() {
        lastLocalControlAt = Date()
    }

    /// 记录一个正在执行的设备操作（仅手动刷新使用）。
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
