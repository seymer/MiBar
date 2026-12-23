import Foundation
import os.log

private nonisolated let logger = Logger(subsystem: "MiBar", category: "MiIOClient")

nonisolated enum MiIOClientError: LocalizedError, Sendable {
    case commandFailed(code: Int, message: String?)
    case commandRejected(String)
    case propertyMissing(String)
    case unsupportedFeature(String)

    /// 返回适合界面展示的设备命令错误说明。
    var errorDescription: String? {
        switch self {
        case let .commandFailed(code, message):
            return String(localized: "台灯拒绝了命令（\(code)）\(message.map { "：\($0)" } ?? "")")
        case let .commandRejected(method):
            return String(localized: "台灯未接受命令：\(method)")
        case let .propertyMissing(name):
            return String(localized: "响应缺少属性：\(name)")
        case let .unsupportedFeature(feature):
            return String(localized: "当前台灯型号不支持\(feature)")
        }
    }
}

/// 命令重试控制流：仅传输层错误重试一次；设备拒绝与取消立即抛出。
nonisolated enum MiIOCommandRetryPolicy {
    static let maxAttempts = 2

    enum FailureKind: Equatable, Sendable {
        case cancelled
        case device
        case transport
    }

    static func failureKind(for error: Error) -> FailureKind {
        if error is CancellationError { return .cancelled }
        if error is MiIOClientError { return .device }
        return .transport
    }

    static func run<T>(_ operation: (Int) async throws -> T) async throws -> T {
        var lastError: Error = DatagramTransportError.timeout
        for attempt in 0..<maxAttempts {
            do {
                return try await operation(attempt)
            } catch {
                switch failureKind(for: error) {
                case .cancelled, .device:
                    throw error
                case .transport:
                    lastError = error
                }
            }
        }
        throw lastError
    }
}

actor MiIOClient {
    private let host: String
    private let token: Data
    private let timeout: TimeInterval
    private var handshake: MiIOHandshake?
    private var requestID = Int.random(in: 1...9_000)
    private var stateRequest: (profile: LightProfile, id: Int, task: Task<LightState, Error>)?
    private var stateRequestID = 0
    private var delayRequest: (profile: LightProfile, id: Int, task: Task<(enabled: Bool, minutes: Int, remain: Int), Error>)?
    private var delayRequestID = 0

    /// 创建一个固定目标 IP 和设备 token 的本地 miIO 客户端。
    init(host: String, tokenHex: String, timeout: TimeInterval = 3) throws {
        guard let token = Data(hexString: tokenHex), token.count == 16 else {
            logger.error("❌ [MiIOClient] 初始化失败: Token 无效（需为 32 位十六进制字符串）")
            throw MiIOCryptoError.invalidToken
        }
        self.host = host
        self.token = token
        self.timeout = timeout
        logger.info("📱 [MiIOClient] 已配置目标台灯: IP=\(host), Token 长度=\(token.count) 字节")
    }

    /// 读取设备上报的型号、固件与硬件版本信息。
    func getDeviceInfo() async throws -> MiIODeviceInfo {
        let response = try await send(method: "miIO.info", params: [MiIOPropertyParameter](), detail: "device-info")
        guard let info = response.deviceInfo else {
            logger.error("❌ [MiIOClient] miIO.info 响应缺少设备信息")
            throw MiIOClientError.propertyMissing("deviceInfo")
        }
        return info
    }

    /// 读取台灯开关、亮度、色温，以及型号支持的模式与延时关灯状态。
    /// 同一时刻相同型号的并发读取会合并为一次设备请求（single-flight），调用方取消不会中断共享请求。
    func getState(profile: LightProfile) async throws -> LightState {
        if let existing = stateRequest, existing.profile == profile {
            return try await existing.task.value
        }
        stateRequestID += 1
        let requestID = stateRequestID
        let task = Task { try await self.fetchState(profile: profile) }
        stateRequest = (profile, requestID, task)
        defer {
            if stateRequest?.id == requestID {
                stateRequest = nil
            }
        }
        return try await task.value
    }

    /// 读取延时关灯状态（用于倒计时轮询，避免刷新整个状态干扰滑块操作）。
    /// 并发调用同样会合并为一次设备请求。
    func getDelayState(profile: LightProfile) async throws -> (enabled: Bool, minutes: Int, remain: Int) {
        if let existing = delayRequest, existing.profile == profile {
            return try await existing.task.value
        }
        delayRequestID += 1
        let requestID = delayRequestID
        let task = Task { try await self.fetchDelayState(profile: profile) }
        delayRequest = (profile, requestID, task)
        defer {
            if delayRequest?.id == requestID {
                delayRequest = nil
            }
        }
        return try await task.value
    }

    /// 实际执行一次完整状态读取。
    private func fetchState(profile: LightProfile) async throws -> LightState {
        if profile.usesLegacyProtocol {
            return try await fetchLegacyState(profile: profile)
        }
        logger.debug("🔄 [MiIOClient] 正在获取台灯状态 (get_properties)...")
        var params: [MiIOPropertyParameter] = [
            .init(did: "power", siid: profile.powerSiid, piid: profile.powerPiid, value: nil),
            .init(did: "brightness", siid: profile.brightnessSiid, piid: profile.brightnessPiid, value: nil),
            .init(did: "color-temperature", siid: profile.temperatureSiid, piid: profile.temperaturePiid, value: nil),
        ]
        if let modePiid = profile.modePiid {
            params.append(.init(did: "mode", siid: profile.modeSiid, piid: modePiid, value: nil))
        }
        if let delay = profile.delay {
            params.append(.init(did: "delay", siid: delay.enableSiid, piid: delay.enablePiid, value: nil))
            params.append(.init(did: "delay-time", siid: delay.timeSiid, piid: delay.timePiid, value: nil))
            if let remainSiid = delay.remainSiid, let remainPiid = delay.remainPiid {
                params.append(.init(did: "delay-remain-time", siid: remainSiid, piid: remainPiid, value: nil))
            }
        }
        // 型号专属可选能力：读取失败时对应字段保持 nil，不影响基础状态。
        if let gradient = profile.gradientTime {
            params.append(.init(did: "on-gradient", siid: gradient.onSiid, piid: gradient.onPiid, value: nil))
            params.append(.init(did: "off-gradient", siid: gradient.offSiid, piid: gradient.offPiid, value: nil))
        }
        if let powerOn = profile.powerOnState {
            params.append(.init(did: "power-on-state", siid: powerOn.siid, piid: powerOn.piid, value: nil))
        }
        if let focus = profile.focusMode {
            params.append(.init(did: "focus-mode", siid: focus.siid, piid: focus.onPiid, value: nil))
            params.append(.init(did: "focus-time", siid: focus.siid, piid: focus.focusTimePiid, value: nil))
            params.append(.init(did: "rest-time", siid: focus.siid, piid: focus.restTimePiid, value: nil))
            params.append(.init(did: "recycle-number", siid: focus.siid, piid: focus.recycleNumberPiid, value: nil))
        }
        if let vendor = profile.vendor {
            if let savePiid = vendor.saveStatePiid {
                params.append(.init(did: "save-state", siid: vendor.siid, piid: savePiid, value: nil))
            }
            if let doubleClick = vendor.doubleClick {
                params.append(.init(did: "double-click-enable", siid: doubleClick.enableSiid, piid: doubleClick.enablePiid, value: nil))
                params.append(.init(did: "double-click", siid: doubleClick.modeSiid, piid: doubleClick.modePiid, value: nil))
            }
            if let pomodoro = vendor.pomodoro {
                params.append(.init(did: "pomodoro-enable", siid: pomodoro.enableSiid, piid: pomodoro.enablePiid, value: nil))
                params.append(.init(did: "work-minutes", siid: pomodoro.workSiid, piid: pomodoro.workPiid, value: nil))
                params.append(.init(did: "break-minutes", siid: pomodoro.breakSiid, piid: pomodoro.breakPiid, value: nil))
            }
            for mode in vendor.customModes {
                params.append(.init(did: "custom-mode-\(mode.id)-brightness", siid: mode.brightnessSiid, piid: mode.brightnessPiid, value: nil))
                params.append(.init(did: "custom-mode-\(mode.id)-temperature", siid: mode.temperatureSiid, piid: mode.temperaturePiid, value: nil))
            }
        }
        let response = try await send(
            method: "get_properties",
            params: params,
            detail: MiIODiagnosticDetail.describe(params)
        )
        let isOn = try propertyValue(in: response, siid: profile.powerSiid, piid: profile.powerPiid, name: String(localized: "开关")).boolValue
        let brightness = try propertyValue(in: response, siid: profile.brightnessSiid, piid: profile.brightnessPiid, name: String(localized: "亮度")).intValue
        let colorTemperature = try propertyValue(in: response, siid: profile.temperatureSiid, piid: profile.temperaturePiid, name: String(localized: "色温")).intValue
        guard let isOn, let brightness, let colorTemperature else {
            logger.error("❌ [MiIOClient] 属性类型不匹配: isOn=\(String(describing: isOn)), brightness=\(String(describing: brightness)), colorTemp=\(String(describing: colorTemperature))")
            throw MiIOClientError.propertyMissing(String(localized: "状态类型不匹配"))
        }

        let tempRange = profile.colorTemperatureRange
        var state = LightState(
            isOn: isOn,
            brightness: min(max(brightness, 1), 100),
            colorTemperature: min(max(colorTemperature, tempRange.lowerBound), tempRange.upperBound)
        )
        if let modePiid = profile.modePiid,
           let mode = optionalValue(in: response, siid: profile.modeSiid, piid: modePiid)?.intValue {
            state.mode = mode
        }
        if let delay = profile.delay {
            let enabled = optionalValue(in: response, siid: delay.enableSiid, piid: delay.enablePiid)?.boolValue ?? false
            let minutes = optionalValue(in: response, siid: delay.timeSiid, piid: delay.timePiid)?.intValue
            let remain: Int? = {
                guard let remainSiid = delay.remainSiid, let remainPiid = delay.remainPiid else { return nil }
                return optionalValue(in: response, siid: remainSiid, piid: remainPiid)?.intValue
            }()
            state.delayEnabled = enabled
            state.delayMinutes = min(max(minutes ?? 30, 1), 60)
            state.delayRemainMinutes = enabled
                ? max(remain ?? state.delayMinutes, 1)
                : 0
        }
        // 型号专属可选能力：任一属性读取失败只让对应字段保持 nil。
        if let gradient = profile.gradientTime {
            if let on = optionalValue(in: response, siid: gradient.onSiid, piid: gradient.onPiid)?.doubleValue {
                state.onGradientTime = gradient.normalized(on)
            }
            if let off = optionalValue(in: response, siid: gradient.offSiid, piid: gradient.offPiid)?.doubleValue {
                state.offGradientTime = gradient.normalized(off)
            }
        }
        if let powerOn = profile.powerOnState,
           let value = optionalValue(in: response, siid: powerOn.siid, piid: powerOn.piid)?.intValue,
           powerOn.isValid(value) {
            state.powerOnState = value
        }
        if let focus = profile.focusMode {
            state.focusModeEnabled = optionalValue(in: response, siid: focus.siid, piid: focus.onPiid)?.looseBoolValue
            state.focusMinutes = optionalValue(in: response, siid: focus.siid, piid: focus.focusTimePiid)?.intValue.map(focus.normalizedFocusMinutes)
            state.restMinutes = optionalValue(in: response, siid: focus.siid, piid: focus.restTimePiid)?.intValue.map(focus.normalizedRestMinutes)
            state.focusRecycleCount = optionalValue(in: response, siid: focus.siid, piid: focus.recycleNumberPiid)?.intValue.map(focus.normalizedRecycleCount)
        }
        if let vendor = profile.vendor {
            if let savePiid = vendor.saveStatePiid {
                state.saveStateEnabled = optionalValue(in: response, siid: vendor.siid, piid: savePiid)?.looseBoolValue
            }
            if let doubleClick = vendor.doubleClick {
                state.doubleClickEnabled = optionalValue(in: response, siid: doubleClick.enableSiid, piid: doubleClick.enablePiid)?.looseBoolValue
                if let mode = optionalValue(in: response, siid: doubleClick.modeSiid, piid: doubleClick.modePiid)?.intValue,
                   doubleClick.isValidMode(mode) {
                    state.doubleClickMode = mode
                }
            }
            if let pomodoro = vendor.pomodoro {
                state.pomodoroEnabled = optionalValue(in: response, siid: pomodoro.enableSiid, piid: pomodoro.enablePiid)?.looseBoolValue
                state.pomodoroWorkMinutes = optionalValue(in: response, siid: pomodoro.workSiid, piid: pomodoro.workPiid)?.intValue.map(pomodoro.normalizedWorkMinutes)
                state.pomodoroBreakMinutes = optionalValue(in: response, siid: pomodoro.breakSiid, piid: pomodoro.breakPiid)?.intValue.map(pomodoro.normalizedBreakMinutes)
            }
            var customModes: [LightCustomModeState] = []
            for mode in vendor.customModes {
                let brightness = optionalValue(in: response, siid: mode.brightnessSiid, piid: mode.brightnessPiid)?.intValue
                let temperature = optionalValue(in: response, siid: mode.temperatureSiid, piid: mode.temperaturePiid)?.intValue
                if let brightness, let temperature {
                    customModes.append(LightCustomModeState(
                        id: mode.id,
                        brightness: mode.normalizedBrightness(brightness),
                        temperature: mode.normalizedTemperature(temperature)
                    ))
                }
            }
            if !customModes.isEmpty {
                state.customModes = customModes
            }
        }
        logger.info("💡 [MiIOClient] 成功获取状态: 电源=\(state.isOn ? "开" : "关"), 亮度=\(state.brightness)%, 色温=\(state.colorTemperature)K, 模式=\(state.mode.map(String.init) ?? "未知"), 延时关灯=\(state.delayEnabled ? "\(state.delayRemainMinutes)分钟" : "关")")
        return state
    }

    /// 实际执行一次延时关灯状态读取。
    private func fetchDelayState(profile: LightProfile) async throws -> (enabled: Bool, minutes: Int, remain: Int) {
        if profile.usesLegacyProtocol {
            return try await fetchLegacyDelayState(profile: profile)
        }
        guard let delay = profile.delay else {
            throw MiIOClientError.unsupportedFeature(String(localized: "延时关灯"))
        }
        var params: [MiIOPropertyParameter] = [
            .init(did: "delay", siid: delay.enableSiid, piid: delay.enablePiid, value: nil),
            .init(did: "delay-time", siid: delay.timeSiid, piid: delay.timePiid, value: nil),
        ]
        if let remainSiid = delay.remainSiid, let remainPiid = delay.remainPiid {
            params.append(.init(did: "delay-remain-time", siid: remainSiid, piid: remainPiid, value: nil))
        }
        let response = try await send(
            method: "get_properties",
            params: params,
            detail: MiIODiagnosticDetail.describe(params)
        )
        let enabled = optionalValue(in: response, siid: delay.enableSiid, piid: delay.enablePiid)?.boolValue ?? false
        let minutes = min(max(optionalValue(in: response, siid: delay.timeSiid, piid: delay.timePiid)?.intValue ?? 30, 1), 60)
        let remain: Int? = {
            guard let remainSiid = delay.remainSiid, let remainPiid = delay.remainPiid else { return nil }
            return optionalValue(in: response, siid: remainSiid, piid: remainPiid)?.intValue
        }()
        return (enabled, minutes, enabled ? max(remain ?? minutes, 1) : 0)
    }

    /// 设置台灯电源状态。
    func setPower(_ isOn: Bool, profile: LightProfile) async throws {
        logger.info("⚡️ [MiIOClient] 设置电源: \(isOn ? "开启" : "关闭")")
        if profile.usesLegacyProtocol {
            try await sendLegacyWrite(
                method: "set_power",
                params: [.string(isOn ? "on" : "off"), .string("sudden"), .int(0)]
            )
            if !isOn, profile.legacy?.supportsDelayOff == true {
                // 关灯后撤销仍在计时的延时任务，避免下次开灯被意外关闭；设备无任务时可能返回错误，忽略即可。
                _ = try? await send(method: "cron_del", params: [JSONValue.int(0)], detail: "cron_del 0")
            }
            return
        }
        try await setProperty(did: "set-power", siid: profile.powerSiid, piid: profile.powerPiid, value: .bool(isOn))
    }

    /// 设置 1 到 100 的台灯亮度；`resetMode` 为真时在同一次请求中切回自由调节模式，避免设备停留在固定模式。
    func setBrightness(_ brightness: Int, profile: LightProfile, resetMode: Bool) async throws {
        let clamped = min(max(brightness, 1), 100)
        logger.info("☀️ [MiIOClient] 设置亮度: \(clamped)%, 切回自由模式=\(resetMode)")
        if profile.usesLegacyProtocol {
            try await sendLegacyWrite(
                method: "set_bright",
                params: [.int(clamped), .string("sudden"), .int(0)]
            )
            return
        }
        // 先切回自由模式再写亮度/色温，避免设备先应用模式预设而覆盖本次写入值。
        var params: [MiIOPropertyParameter] = []
        if resetMode, let freeMode = profile.freeModeValue, let modePiid = profile.modePiid {
            params.append(.init(did: "set-mode", siid: profile.modeSiid, piid: modePiid, value: .int(freeMode)))
        }
        params.append(.init(did: "set-brightness", siid: profile.brightnessSiid, piid: profile.brightnessPiid, value: .int(clamped)))
        try await setProperties(params)
    }

    /// 设置型号允许范围内的色温；`resetMode` 为真时在同一次请求中切回自由调节模式。
    func setColorTemperature(_ temperature: Int, profile: LightProfile, resetMode: Bool) async throws {
        let range = profile.colorTemperatureRange
        let clamped = min(max(temperature, range.lowerBound), range.upperBound)
        logger.info("🌡️ [MiIOClient] 设置色温: \(clamped)K, 切回自由模式=\(resetMode)")
        if profile.usesLegacyProtocol {
            try await sendLegacyWrite(
                method: "set_ct_abx",
                params: [.int(clamped), .string("sudden"), .int(0)]
            )
            return
        }
        // 先切回自由模式再写色温，避免设备先应用模式预设而覆盖本次写入值。
        var params: [MiIOPropertyParameter] = []
        if resetMode, let freeMode = profile.freeModeValue, let modePiid = profile.modePiid {
            params.append(.init(did: "set-mode", siid: profile.modeSiid, piid: modePiid, value: .int(freeMode)))
        }
        params.append(.init(did: "set-color-temperature", siid: profile.temperatureSiid, piid: profile.temperaturePiid, value: .int(clamped)))
        try await setProperties(params)
    }

    /// 切换官方灯光模式，由设备应用该模式对应的亮度与色温。
    func setMode(_ mode: Int, profile: LightProfile) async throws {
        guard let modePiid = profile.modePiid else {
            throw MiIOClientError.unsupportedFeature(String(localized: "灯光模式"))
        }
        logger.info("🎛️ [MiIOClient] 切换灯光模式: \(mode)")
        try await setProperty(did: "set-mode", siid: profile.modeSiid, piid: modePiid, value: .int(mode))
    }

    /// 开启延时关灯：先写入时长再开启倒计时，避免设备按旧时长开始计时。
    func setDelayOff(minutes: Int, profile: LightProfile) async throws {
        let clamped = min(max(minutes, 1), 60)
        if profile.usesLegacyProtocol {
            guard profile.legacy?.supportsDelayOff == true else {
                throw MiIOClientError.unsupportedFeature(String(localized: "延时关灯"))
            }
            logger.info("⏱️ [MiIOClient] 开启延时关灯（旧版 cron_add）: \(clamped) 分钟")
            try await sendLegacyWrite(method: "cron_add", params: [.int(0), .int(clamped)])
            return
        }
        guard let delay = profile.delay else {
            throw MiIOClientError.unsupportedFeature(String(localized: "延时关灯"))
        }
        logger.info("⏱️ [MiIOClient] 开启延时关灯: \(clamped) 分钟")
        try await setProperty(did: "set-delay-time", siid: delay.timeSiid, piid: delay.timePiid, value: .int(clamped))
        try await setProperty(did: "set-delay", siid: delay.enableSiid, piid: delay.enablePiid, value: .bool(true))
    }

    /// 取消延时关灯。
    func cancelDelayOff(profile: LightProfile) async throws {
        if profile.usesLegacyProtocol {
            guard profile.legacy?.supportsDelayOff == true else {
                throw MiIOClientError.unsupportedFeature(String(localized: "延时关灯"))
            }
            logger.info("⏱️ [MiIOClient] 取消延时关灯（旧版 cron_del）")
            do {
                try await sendLegacyWrite(method: "cron_del", params: [.int(0)])
            } catch {
                // 设备没有 cron 任务时会拒绝 cron_del，与 set_power(false) 一样按幂等成功处理；
                // 只吞掉设备拒绝，网络/超时等真实故障仍抛给调用方。
                guard Self.isBenignLegacyCancelRejection(error) else { throw error }
                logger.warning("⚠️ [MiIOClient] 旧版 cron_del 无定时任务，按已取消处理: \(error.localizedDescription)")
            }
            return
        }
        guard let delay = profile.delay else {
            throw MiIOClientError.unsupportedFeature(String(localized: "延时关灯"))
        }
        logger.info("⏱️ [MiIOClient] 取消延时关灯")
        try await setProperty(did: "cancel-delay", siid: delay.enableSiid, piid: delay.enablePiid, value: .bool(false))
    }

    /// 纯逻辑：旧版 cron_del 的设备拒绝（“无任务”）视为幂等成功，其余错误保持失败。
    /// 抽成静态函数便于不依赖网络直接测试。
    nonisolated static func isBenignLegacyCancelRejection(_ error: Error) -> Bool {
        if case MiIOClientError.commandRejected = error { return true }
        return false
    }

    /// 纯逻辑：写盘调度时捕获的代数与当前代数一致才允许写入，避免清除历史后被旧任务复活。
    nonisolated static func shouldWriteHistory(generation: UInt64, current: UInt64) -> Bool {
        generation == current
    }

    /// 按 MAC 查询当前代数的版本，MAC 不存在时当前代数视为 0；用于验证设备间隔离。
    nonisolated static func shouldWriteHistory(
        generation: UInt64,
        currentByMAC: [String: UInt64],
        mac: String
    ) -> Bool {
        shouldWriteHistory(generation: generation, current: currentByMAC[mac, default: 0])
    }

    // MARK: - 旧版 Yeelight miIO 协议（米家台灯）

    /// 读取旧版设备状态：`get_prop ["power","bright","ct","delayoff"]`。
    private func fetchLegacyState(profile: LightProfile) async throws -> LightState {
        logger.debug("🔄 [MiIOClient] 正在获取台灯状态 (旧版 get_prop)...")
        var keys: [JSONValue] = [.string("power"), .string("bright"), .string("ct")]
        if profile.legacy?.supportsDelayOff == true {
            keys.append(.string("delayoff"))
        }
        let response = try await send(
            method: "get_prop",
            params: keys,
            detail: MiIODiagnosticDetail.describe(keys)
        )
        guard let values = response.legacyResult,
              let state = MiIOLegacyProtocol.parseState(values, profile: profile) else {
            logger.error("❌ [MiIOClient] 旧版 get_prop 响应无法解析")
            throw MiIOClientError.propertyMissing(String(localized: "状态"))
        }
        logger.info("💡 [MiIOClient] 成功获取状态（旧版协议）: 电源=\(state.isOn ? "开" : "关"), 亮度=\(state.brightness)%, 色温=\(state.colorTemperature)K, 延时关灯=\(state.delayEnabled ? "\(state.delayRemainMinutes)分钟" : "关")")
        return state
    }

    /// 读取旧版延时关灯剩余时间：`get_prop ["delayoff"]`。
    private func fetchLegacyDelayState(profile: LightProfile) async throws -> (enabled: Bool, minutes: Int, remain: Int) {
        guard profile.legacy?.supportsDelayOff == true else {
            throw MiIOClientError.unsupportedFeature(String(localized: "延时关灯"))
        }
        let keys: [JSONValue] = [.string("delayoff")]
        let response = try await send(
            method: "get_prop",
            params: keys,
            detail: MiIODiagnosticDetail.describe(keys)
        )
        guard let values = response.legacyResult, !values.isEmpty else {
            logger.error("❌ [MiIOClient] 旧版延时关灯响应无法解析")
            throw MiIOClientError.propertyMissing("delayoff")
        }
        return MiIOLegacyProtocol.parseDelayState(values)
    }

    /// 发送旧版写命令并校验设备返回 `["ok"]`。
    private func sendLegacyWrite(method: String, params: [JSONValue]) async throws {
        let response = try await send(
            method: method,
            params: params,
            detail: MiIODiagnosticDetail.describe(params)
        )
        guard MiIOLegacyProtocol.isOK(response.legacyResult) else {
            logger.error("❌ [MiIOClient] 旧版命令未被设备接受: method=\(method)")
            throw MiIOClientError.commandRejected(method)
        }
    }

    // MARK: - 型号专属能力

    /// 设置 lamp38 开/关灯渐变时间（秒，0.5 秒步进）。
    func setGradientTime(on: Double, off: Double, profile: LightProfile) async throws {
        guard let gradient = profile.gradientTime else {
            throw MiIOClientError.unsupportedFeature(String(localized: "开关灯渐变时间"))
        }
        let normalizedOn = gradient.normalized(on)
        let normalizedOff = gradient.normalized(off)
        logger.info("🌗 [MiIOClient] 设置渐变时间: 开灯=\(normalizedOn)s, 关灯=\(normalizedOff)s")
        try await setProperties([
            .init(did: "set-on-gradient", siid: gradient.onSiid, piid: gradient.onPiid, value: .double(normalizedOn)),
            .init(did: "set-off-gradient", siid: gradient.offSiid, piid: gradient.offPiid, value: .double(normalizedOff)),
        ])
    }

    /// 设置 lamp38 上电默认状态（0 断电记忆 / 1 上电打开 / 2 上电关闭）。
    func setPowerOnState(_ value: Int, profile: LightProfile) async throws {
        guard let powerOn = profile.powerOnState else {
            throw MiIOClientError.unsupportedFeature(String(localized: "上电默认状态"))
        }
        guard powerOn.isValid(value) else {
            throw MiIOClientError.commandFailed(code: -1, message: String(localized: "无效的上电状态选项"))
        }
        logger.info("🔌 [MiIOClient] 设置上电默认状态: \(value)")
        try await setProperty(did: "set-power-on-state", siid: powerOn.siid, piid: powerOn.piid, value: .int(value))
    }

    /// 设置 lamp38 专注模式：专注时长、休息时长、循环次数与开关。
    func setFocusMode(
        enabled: Bool,
        focusMinutes: Int,
        restMinutes: Int,
        recycleCount: Int,
        profile: LightProfile
    ) async throws {
        guard let focus = profile.focusMode else {
            throw MiIOClientError.unsupportedFeature(String(localized: "专注模式"))
        }
        let focusValue = focus.normalizedFocusMinutes(focusMinutes)
        let restValue = focus.normalizedRestMinutes(restMinutes)
        let recycleValue = focus.normalizedRecycleCount(recycleCount)
        logger.info("🎯 [MiIOClient] 设置专注模式: 开关=\(enabled), 专注=\(focusValue)分, 休息=\(restValue)分, 循环=\(recycleValue)次")
        try await setProperties([
            .init(did: "set-focus-time", siid: focus.siid, piid: focus.focusTimePiid, value: .int(focusValue)),
            .init(did: "set-rest-time", siid: focus.siid, piid: focus.restTimePiid, value: .int(restValue)),
            .init(did: "set-recycle-number", siid: focus.siid, piid: focus.recycleNumberPiid, value: .int(recycleValue)),
            .init(did: "set-focus-mode", siid: focus.siid, piid: focus.onPiid, value: .bool(enabled)),
        ])
    }

    /// 设置 lamp22 vendor `save-state`（断电记忆）。
    func setSaveState(_ enabled: Bool, profile: LightProfile) async throws {
        guard let vendor = profile.vendor, let piid = vendor.saveStatePiid else {
            throw MiIOClientError.unsupportedFeature(String(localized: "断电记忆"))
        }
        logger.info("💾 [MiIOClient] 设置保存状态: \(enabled)")
        try await setProperty(did: "set-save-state", siid: vendor.siid, piid: piid, value: .bool(enabled))
    }

    /// 设置 lamp22 双击行为（使能 + 模式值：番茄钟 / 延时关灯）。
    func setDoubleClick(enabled: Bool, mode: Int, profile: LightProfile) async throws {
        guard let doubleClick = profile.vendor?.doubleClick else {
            throw MiIOClientError.unsupportedFeature(String(localized: "双击行为"))
        }
        guard doubleClick.isValidMode(mode) else {
            throw MiIOClientError.commandFailed(code: -1, message: String(localized: "无效的双击模式"))
        }
        logger.info("🖱️ [MiIOClient] 设置双击行为: 开关=\(enabled), 模式=\(mode)")
        try await setProperties([
            .init(did: "set-double-click-enable", siid: doubleClick.enableSiid, piid: doubleClick.enablePiid, value: .bool(enabled)),
            .init(did: "set-double-click-mode", siid: doubleClick.modeSiid, piid: doubleClick.modePiid, value: .int(mode)),
        ])
    }

    /// 设置 lamp22 设备端番茄钟：工作时长、休息时长与开关。
    func setPomodoro(enabled: Bool, workMinutes: Int, breakMinutes: Int, profile: LightProfile) async throws {
        guard let pomodoro = profile.vendor?.pomodoro else {
            throw MiIOClientError.unsupportedFeature(String(localized: "设备端番茄钟"))
        }
        let work = pomodoro.normalizedWorkMinutes(workMinutes)
        let rest = pomodoro.normalizedBreakMinutes(breakMinutes)
        logger.info("🍅 [MiIOClient] 设置番茄钟: 开关=\(enabled), 工作=\(work)分, 休息=\(rest)分")
        try await setProperties([
            .init(did: "set-work-minutes", siid: pomodoro.workSiid, piid: pomodoro.workPiid, value: .int(work)),
            .init(did: "set-break-minutes", siid: pomodoro.breakSiid, piid: pomodoro.breakPiid, value: .int(rest)),
            .init(did: "set-pomodoro-enable", siid: pomodoro.enableSiid, piid: pomodoro.enablePiid, value: .bool(enabled)),
        ])
    }

    /// 写入 lamp22 自定义模式（My Mode）的亮度与色温；仅保存预设值，不负责激活。
    func setCustomMode(brightness: Int, temperature: Int, capability: LightCustomModeCapability) async throws {
        let brightnessValue = capability.normalizedBrightness(brightness)
        let temperatureValue = capability.normalizedTemperature(temperature)
        logger.info("🎨 [MiIOClient] 设置自定义模式 \(capability.id): 亮度=\(brightnessValue)%, 色温=\(temperatureValue)K")
        try await setProperties([
            .init(did: "set-custom-mode-\(capability.id)-brightness", siid: capability.brightnessSiid, piid: capability.brightnessPiid, value: .int(brightnessValue)),
            .init(did: "set-custom-mode-\(capability.id)-temperature", siid: capability.temperatureSiid, piid: capability.temperaturePiid, value: .int(temperatureValue)),
        ])
    }

    /// 执行设备端动作（当前仅暴露无参动作，如 toggle）。
    func performAction(_ action: LightDeviceAction) async throws {
        logger.info("🎬 [MiIOClient] 执行设备端动作: \(action.id) (siid=\(action.siid), aiid=\(action.aiid))")
        let actionParams = [
            MiIOActionParameter(did: action.id, siid: action.siid, aiid: action.aiid, input: []),
        ]
        let response = try await send(
            method: "action",
            params: actionParams,
            detail: MiIODiagnosticDetail.describe(actionParams)
        )
        guard let results = response.result, !results.isEmpty else {
            logger.error("❌ [MiIOClient] 执行动作 \(action.id) 失败: 响应缺少 result")
            throw MiIOClientError.propertyMissing(action.id)
        }
        if let failed = results.first(where: { $0.code != 0 }) {
            let code = failed.code ?? -1
            logger.error("❌ [MiIOClient] 动作 \(action.id) 被设备拒绝，错误代码: \(code)")
            throw MiIOClientError.commandFailed(code: code, message: nil)
        }
    }

    /// 写入 light 服务中的一个属性并验证设备返回码。
    private func setProperty(did: String, siid: Int = 2, piid: Int, value: JSONValue) async throws {
        try await setProperties([.init(did: did, siid: siid, piid: piid, value: value)])
    }

    /// 写入一个或多个属性，并逐项验证设备返回码。
    private func setProperties(_ params: [MiIOPropertyParameter]) async throws {
        let response = try await send(
            method: "set_properties",
            params: params,
            detail: MiIODiagnosticDetail.describe(params)
        )
        guard let results = response.result, !results.isEmpty else {
            let name = params.first?.did ?? String(localized: "属性")
            logger.error("❌ [MiIOClient] 写入属性 \(name) 失败: 响应缺少 result")
            throw MiIOClientError.propertyMissing(name)
        }
        if let failed = results.first(where: { $0.code != 0 }) {
            let code = failed.code ?? -1
            logger.error("❌ [MiIOClient] 写入属性被设备拒绝，错误代码: \(code)")
            throw MiIOClientError.commandFailed(code: code, message: nil)
        }
    }

    /// 发送命令；首次因网络/握手过期失败时重新握手并仅重试一次，设备明确拒绝或任务取消时不重试。
    /// 每次命令（含重试后的最终结果）都会写入内存诊断缓冲，仅记录方法、siid/piid、耗时与错误码。
    private func send<Param: Encodable & Sendable>(
        method: String,
        params: [Param],
        detail: String
    ) async throws -> MiIOResponse {
        let startedAt = Date()
        func record(_ outcome: MiIODiagnosticEntry.Outcome) {
            let duration = Int((Date().timeIntervalSince(startedAt) * 1000).rounded())
            MiIODiagnostics.shared.record(
                MiIODiagnosticEntry(
                    timestamp: startedAt,
                    method: method,
                    detail: detail,
                    durationMilliseconds: duration,
                    outcome: outcome
                )
            )
        }
        do {
            return try await MiIOCommandRetryPolicy.run { attempt in
                do {
                    try Task.checkCancellation()
                    let activeHandshake = try await ensureHandshake(force: attempt > 0)
                    let reqID = nextRequestID()
                    let request = MiIORequest(id: reqID, method: method, params: params)
                    let payload = try JSONEncoder().encode(request)
                    let elapsed = max(0, Date().timeIntervalSince(activeHandshake.receivedAt))
                    let timestamp = activeHandshake.timestamp &+ UInt32(elapsed.rounded(.down)) &+ 1
                    let packet = try MiIOPacket.buildCommand(
                        payload: payload,
                        token: token,
                        deviceID: activeHandshake.deviceID,
                        timestamp: timestamp
                    )
                    logger.debug("📤 [MiIOClient] 发送命令 (尝试 \(attempt + 1)): method=\(method), reqID=\(reqID), devID=\(activeHandshake.deviceID)")
                    let responseData = try await DatagramTransport.exchange(packet, host: host, timeout: timeout)
                    let response = try MiIOPacket.parseResponse(responseData, token: token)
                    if let error = response.error {
                        logger.error("❌ [MiIOClient] 设备返回错误: code=\(error.code), msg=\(error.message ?? "")")
                        throw MiIOClientError.commandFailed(code: error.code, message: error.message)
                    }
                    logger.debug("📥 [MiIOClient] 成功收到命令响应: method=\(method)")
                    record(.success)
                    return response
                } catch is CancellationError {
                    record(.cancelled)
                    throw CancellationError()
                } catch let clientError as MiIOClientError {
                    if case let .commandFailed(code, message) = clientError {
                        record(.deviceError(code: code, message: message))
                    } else {
                        record(.clientError(clientError.errorDescription ?? String(localized: "未知错误")))
                    }
                    throw clientError
                } catch {
                    logger.warning("⚠️ [MiIOClient] 命令发送失败 (尝试 \(attempt + 1)): \(error.localizedDescription)")
                    handshake = nil
                    throw error
                }
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch let clientError as MiIOClientError {
            throw clientError
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            record(.transportError(message))
            throw error
        }
    }

    /// 获取近期握手信息，超过 30 秒或强制刷新时重新握手。
    private func ensureHandshake(force: Bool) async throws -> MiIOHandshake {
        if !force,
           let handshake,
           Date().timeIntervalSince(handshake.receivedAt) < 30 {
            return handshake
        }
        logger.debug("🤝 [MiIOClient] 发起 UDP Hello 握手 -> \(self.host)")
        let data = try await DatagramTransport.exchange(MiIOPacket.hello, host: host, timeout: timeout)
        let freshHandshake = try MiIOPacket.parseHandshake(data)
        handshake = freshHandshake
        logger.info("🤝 [MiIOClient] 握手成功! deviceID=\(freshHandshake.deviceID), timestamp=\(freshHandshake.timestamp)")
        return freshHandshake
    }


    /// 生成 1 到 9999 循环使用的请求序号。
    private func nextRequestID() -> Int {
        requestID += 1
        if requestID >= 9_999 { requestID = 1 }
        return requestID
    }

    /// 从响应中找到指定 MIoT 属性并检查单项返回码。
    private func propertyValue(
        in response: MiIOResponse,
        siid: Int,
        piid: Int,
        name: String
    ) throws -> JSONValue {
        guard let result = response.result?.first(where: { $0.siid == siid && $0.piid == piid }) else {
            throw MiIOClientError.propertyMissing(name)
        }
        guard result.code == 0 else {
            throw MiIOClientError.commandFailed(code: result.code ?? -1, message: nil)
        }
        guard let value = result.value else {
            throw MiIOClientError.propertyMissing(name)
        }
        return value
    }

    /// 读取可选属性：设备不支持或返回错误码时返回 nil，不影响核心状态读取。
    private func optionalValue(in response: MiIOResponse, siid: Int, piid: Int) -> JSONValue? {
        guard let result = response.result?.first(where: { $0.siid == siid && $0.piid == piid }),
              result.code == 0 else {
            return nil
        }
        return result.value
    }
}
