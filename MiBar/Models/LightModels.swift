import Foundation

/// 台灯当前可控状态。
nonisolated struct LightState: Sendable, Equatable {
    var isOn = false
    var brightness = 50
    var colorTemperature = 4_000
    /// 设备当前灯光模式值（见 `LightProfile.modes`），设备不支持或尚未读取时为 nil。
    var mode: Int?
    /// 是否已开启延时关灯。
    var delayEnabled = false
    /// 用户设置的延时关灯时长（分钟）。
    var delayMinutes = 30
    /// 距离延时关灯的剩余分钟数，未开启时为 0。
    var delayRemainMinutes = 0

    // MARK: 型号专属能力（设备不支持或读取失败时为 nil）

    /// lamp38：开灯渐变时间（秒）。
    var onGradientTime: Double?
    /// lamp38：关灯渐变时间（秒）。
    var offGradientTime: Double?
    /// lamp38：上电默认状态选项值（见 `LightPowerOnStateCapability.options`）。
    var powerOnState: Int?
    /// lamp38：专注模式开关。
    var focusModeEnabled: Bool?
    /// lamp38：专注时长（分钟）。
    var focusMinutes: Int?
    /// lamp38：休息时长（分钟）。
    var restMinutes: Int?
    /// lamp38：专注循环次数。
    var focusRecycleCount: Int?
    /// lamp22：断电记忆开关（vendor `save-state`）。
    var saveStateEnabled: Bool?
    /// lamp22：双击使能。
    var doubleClickEnabled: Bool?
    /// lamp22：双击行为值（番茄钟 / 延时关灯）。
    var doubleClickMode: Int?
    /// lamp22：设备端番茄钟开关。
    var pomodoroEnabled: Bool?
    /// lamp22：设备端番茄钟工作时长（分钟）。
    var pomodoroWorkMinutes: Int?
    /// lamp22：设备端番茄钟休息时长（分钟）。
    var pomodoroBreakMinutes: Int?
    /// lamp22：自定义模式 My Mode 1–4 的亮度与色温。
    var customModes: [LightCustomModeState]?

    /// 读取失败时保留上一次成功读取的型号专属字段，避免瞬时读取失败导致设置项闪烁消失。
    mutating func preserveMissingCapabilities(from previous: LightState) {
        if mode == nil { mode = previous.mode }
        if onGradientTime == nil { onGradientTime = previous.onGradientTime }
        if offGradientTime == nil { offGradientTime = previous.offGradientTime }
        if powerOnState == nil { powerOnState = previous.powerOnState }
        if focusModeEnabled == nil { focusModeEnabled = previous.focusModeEnabled }
        if focusMinutes == nil { focusMinutes = previous.focusMinutes }
        if restMinutes == nil { restMinutes = previous.restMinutes }
        if focusRecycleCount == nil { focusRecycleCount = previous.focusRecycleCount }
        if saveStateEnabled == nil { saveStateEnabled = previous.saveStateEnabled }
        if doubleClickEnabled == nil { doubleClickEnabled = previous.doubleClickEnabled }
        if doubleClickMode == nil { doubleClickMode = previous.doubleClickMode }
        if pomodoroEnabled == nil { pomodoroEnabled = previous.pomodoroEnabled }
        if pomodoroWorkMinutes == nil { pomodoroWorkMinutes = previous.pomodoroWorkMinutes }
        if pomodoroBreakMinutes == nil { pomodoroBreakMinutes = previous.pomodoroBreakMinutes }
        if customModes == nil { customModes = previous.customModes }
    }
}

/// 自定义模式（My Mode）当前值。
nonisolated struct LightCustomModeState: Identifiable, Sendable, Equatable {
    let id: Int
    var brightness: Int
    var temperature: Int
}

/// 设备支持的灯光模式选项（对应 MIoT 的 mode 属性枚举），或内置预设场景。
nonisolated struct LightModeOption: Identifiable, Codable, Sendable, Equatable {
    let id: Int
    let title: String
    /// 内置预设场景的目标亮度（1–100）；官方模式为 nil。
    var presetBrightness: Int? = nil
    /// 内置预设场景的目标色温（K）；官方模式为 nil。
    var presetColorTemperature: Int? = nil

    /// 是否为内置预设场景（通过「开灯 + 亮度 + 色温」模拟，而非写入设备 mode 属性）。
    var isPresetScene: Bool {
        presetBrightness != nil && presetColorTemperature != nil
    }
}

extension LightModeOption {
    /// 官方模式对应的 SF Symbol 图标。
    var icon: String {
        switch title {
        case String(localized: "阅读"):
            return "book.fill"
        case String(localized: "电脑"):
            return "laptopcomputer"
        case String(localized: "温馨"):
            return "heart.fill"
        case String(localized: "休闲"):
            return "cup.and.saucer.fill"
        case String(localized: "办公"):
            return "briefcase.fill"
        case String(localized: "娱乐"):
            return "gamecontroller.fill"
        default:
            return "slider.horizontal.3"
        }
    }
}

/// 延时关灯相关 MIoT 属性位置（不同型号属性编号不同）。
nonisolated struct LightDelayCapability: Codable, Sendable, Equatable {
    let enableSiid: Int
    let enablePiid: Int
    let timeSiid: Int
    let timePiid: Int
    let remainSiid: Int?
    let remainPiid: Int?
}

/// 旧版 Yeelight miIO 协议能力（如米家台灯）。
/// 使用 `get_prop` / `set_power` / `set_bright` / `set_ct_abx` 等旧版命令，而不是 MIoT 的 `get_properties`。
nonisolated struct LightLegacyCapability: Codable, Sendable, Equatable {
    /// 是否支持延时关灯（`cron_add` / `cron_get` / `cron_del`）。
    let supportsDelayOff: Bool
}

/// 开关灯渐变时间属性位置与取值范围（秒）。
nonisolated struct LightGradientTimeCapability: Codable, Sendable, Equatable {
    let onSiid: Int
    let onPiid: Int
    let offSiid: Int
    let offPiid: Int
    let range: ClosedRange<Double>

    /// 归一化渐变时间：限制在能力范围内并按 0.5 秒步进取整。
    func normalized(_ value: Double) -> Double {
        let clamped = min(max(value, range.lowerBound), range.upperBound)
        let stepped = (clamped * 2).rounded() / 2
        return min(max(stepped, range.lowerBound), range.upperBound)
    }
}

/// 上电默认状态选项。
nonisolated struct LightPowerOnStateOption: Identifiable, Codable, Sendable, Equatable {
    let id: Int
    let title: String
}

/// 上电默认状态属性位置与选项列表。
nonisolated struct LightPowerOnStateCapability: Codable, Sendable, Equatable {
    let siid: Int
    let piid: Int
    let options: [LightPowerOnStateOption]

    /// 判断选项值是否在设备支持的枚举内。
    func isValid(_ value: Int) -> Bool {
        options.contains { $0.id == value }
    }
}

/// 专注模式属性位置与取值范围。
nonisolated struct LightFocusModeCapability: Codable, Sendable, Equatable {
    let siid: Int
    let onPiid: Int
    let focusTimePiid: Int
    let restTimePiid: Int
    let recycleNumberPiid: Int
    let focusTimeRange: ClosedRange<Int>
    let restTimeRange: ClosedRange<Int>
    let recycleRange: ClosedRange<Int>

    func normalizedFocusMinutes(_ value: Int) -> Int {
        min(max(value, focusTimeRange.lowerBound), focusTimeRange.upperBound)
    }

    func normalizedRestMinutes(_ value: Int) -> Int {
        min(max(value, restTimeRange.lowerBound), restTimeRange.upperBound)
    }

    func normalizedRecycleCount(_ value: Int) -> Int {
        min(max(value, recycleRange.lowerBound), recycleRange.upperBound)
    }
}

/// 设备端动作定义（miIO `action` 方法）。
nonisolated struct LightDeviceAction: Codable, Sendable, Equatable {
    let id: String
    let siid: Int
    let aiid: Int
}

/// 自定义模式（如 lamp22 的 My Mode 1–4）亮度/色温属性位置。
nonisolated struct LightCustomModeCapability: Identifiable, Codable, Sendable, Equatable {
    let id: Int
    let brightnessSiid: Int
    let brightnessPiid: Int
    let temperatureSiid: Int
    let temperaturePiid: Int
    let brightnessRange: ClosedRange<Int>
    let temperatureRange: ClosedRange<Int>

    func normalizedBrightness(_ value: Int) -> Int {
        min(max(value, brightnessRange.lowerBound), brightnessRange.upperBound)
    }

    func normalizedTemperature(_ value: Int) -> Int {
        min(max(value, temperatureRange.lowerBound), temperatureRange.upperBound)
    }
}

/// 设备端番茄钟属性位置与范围。
nonisolated struct LightPomodoroCapability: Codable, Sendable, Equatable {
    let enableSiid: Int
    let enablePiid: Int
    let workSiid: Int
    let workPiid: Int
    let workRange: ClosedRange<Int>
    let breakSiid: Int
    let breakPiid: Int
    let breakRange: ClosedRange<Int>

    func normalizedWorkMinutes(_ value: Int) -> Int {
        min(max(value, workRange.lowerBound), workRange.upperBound)
    }

    func normalizedBreakMinutes(_ value: Int) -> Int {
        min(max(value, breakRange.lowerBound), breakRange.upperBound)
    }
}

/// 双击行为配置（番茄钟 / 延时关灯）。
nonisolated struct LightDoubleClickCapability: Codable, Sendable, Equatable {
    let enableSiid: Int
    let enablePiid: Int
    let modeSiid: Int
    let modePiid: Int
    let pomodoroValue: Int
    let delayOffValue: Int

    /// 判断双击模式值是否为设备支持的枚举。
    func isValidMode(_ value: Int) -> Bool {
        value == pomodoroValue || value == delayOffValue
    }
}

/// 基础灯光服务（开关/亮度/色温）的属性位置。
/// 内置型号默认使用 siid 2、piid 1/2/3；动态解析的型号按 MIoT 规格中的 light 服务与属性 iid 填写。
nonisolated struct LightBasicCapability: Codable, Sendable, Equatable {
    let siid: Int
    let powerPiid: Int
    let brightnessPiid: Int
    let temperaturePiid: Int
}

/// 型号 vendor 扩展能力（当前用于 lamp22）。
nonisolated struct LightVendorCapability: Codable, Sendable, Equatable {
    let siid: Int
    let saveStatePiid: Int?
    let doubleClick: LightDoubleClickCapability?
    let pomodoro: LightPomodoroCapability?
    let customModes: [LightCustomModeCapability]
}

/// 单个台灯型号的能力描述：色温范围、模式枚举、延时关灯与型号专属能力。
nonisolated struct LightProfile: Codable, Sendable, Equatable {
    let colorTemperatureRange: ClosedRange<Int>
    let modeSiid: Int
    let modePiid: Int?
    let modes: [LightModeOption]
    /// 手动调节亮度/色温时应切回的“自由调节”模式值；无此概念的型号为 nil。
    let freeModeValue: Int?
    let delay: LightDelayCapability?
    var gradientTime: LightGradientTimeCapability? = nil
    var powerOnState: LightPowerOnStateCapability? = nil
    var focusMode: LightFocusModeCapability? = nil
    var actions: [LightDeviceAction] = []
    var vendor: LightVendorCapability? = nil
    /// 基础灯光属性位置；为 nil 时沿用内置默认值 siid 2 / piid 1、2、3。
    var light: LightBasicCapability? = nil
    /// 旧版 Yeelight 本地协议能力；非 nil 时该型号通过旧版 miIO 命令控制，不走 MIoT 属性读写。
    var legacy: LightLegacyCapability? = nil

    /// 是否使用旧版 Yeelight miIO 协议（如米家台灯）。
    var usesLegacyProtocol: Bool {
        legacy != nil
    }

    var supportsModes: Bool {
        modePiid != nil && !modes.isEmpty
    }

    /// 是否使用内置预设场景（没有官方模式的型号，如米家台灯一代）。
    var usesPresetScenes: Bool {
        modes.isEmpty
    }

    /// 没有官方模式时提供的内置预设场景（开灯 + 亮度 + 色温）；有官方模式时为空。
    var presetScenes: [LightModeOption] {
        modes.isEmpty ? Self.makePresetScenes(for: colorTemperatureRange) : []
    }

    /// 面板、菜单与快捷键统一使用的场景列表：有官方模式用官方模式，否则用内置预设场景。
    var sceneOptions: [LightModeOption] {
        modes.isEmpty ? presetScenes : modes
    }

    /// 是否至少有一个可用场景。
    var supportsScenes: Bool {
        !sceneOptions.isEmpty
    }

    /// 预设场景模式下，按当前亮度与色温反查命中的场景 ID；未命中返回 nil。
    func presetSceneID(brightness: Int, colorTemperature: Int) -> Int? {
        guard usesPresetScenes else { return nil }
        return presetScenes.first(where: {
            $0.presetBrightness == brightness && $0.presetColorTemperature == colorTemperature
        })?.id
    }

    /// 内置预设场景定义：ID 使用负数，避免与官方模式枚举值混淆。
    nonisolated static func makePresetScenes(for range: ClosedRange<Int>) -> [LightModeOption] {
        func clamped(_ kelvin: Int) -> Int {
            min(max(kelvin, range.lowerBound), range.upperBound)
        }
        return [
            LightModeOption(id: -1, title: String(localized: "阅读"), presetBrightness: 90, presetColorTemperature: clamped(4_200)),
            LightModeOption(id: -2, title: String(localized: "电脑"), presetBrightness: 75, presetColorTemperature: clamped(5_200)),
            LightModeOption(id: -3, title: String(localized: "温馨"), presetBrightness: 40, presetColorTemperature: clamped(2_700)),
            LightModeOption(id: -4, title: String(localized: "休闲"), presetBrightness: 55, presetColorTemperature: clamped(3_000)),
            LightModeOption(id: -5, title: String(localized: "办公"), presetBrightness: 100, presetColorTemperature: clamped(5_800)),
            LightModeOption(id: -6, title: String(localized: "娱乐"), presetBrightness: 65, presetColorTemperature: clamped(3_500)),
        ]
    }

    var supportsDelayOff: Bool {
        delay != nil || legacy?.supportsDelayOff == true
    }

    /// 是否存在可在「型号专属设置」中展示的能力。
    var supportsModelSpecificSettings: Bool {
        gradientTime != nil
            || powerOnState != nil
            || focusMode != nil
            || vendor != nil
            || !actions.isEmpty
    }

    // MARK: 基础属性位置（带内置默认值）

    var powerSiid: Int { light?.siid ?? 2 }
    var powerPiid: Int { light?.powerPiid ?? 1 }
    var brightnessSiid: Int { light?.siid ?? 2 }
    var brightnessPiid: Int { light?.brightnessPiid ?? 2 }
    var temperatureSiid: Int { light?.siid ?? 2 }
    var temperaturePiid: Int { light?.temperaturePiid ?? 3 }
}

/// MIoT 请求和响应使用的 JSON 值。
nonisolated enum JSONValue: Codable, Sendable, Equatable {
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case null

    /// 按具体 JSON 基础类型解码，避免把布尔值误判为数字。
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Int.self) {
            self = .int(value)
        } else if let value = try? container.decode(Double.self) {
            self = .double(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else {
            throw DecodingError.typeMismatch(
                JSONValue.self,
                .init(codingPath: decoder.codingPath, debugDescription: "不支持的 JSON 值")
            )
        }
    }

    /// 将枚举值编码回 MIoT 接受的 JSON 基础类型。
    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case let .bool(value):
            try container.encode(value)
        case let .int(value):
            try container.encode(value)
        case let .double(value):
            try container.encode(value)
        case let .string(value):
            try container.encode(value)
        case .null:
            try container.encodeNil()
        }
    }

    /// 返回布尔值，类型不匹配时返回 nil。
    var boolValue: Bool? {
        guard case let .bool(value) = self else { return nil }
        return value
    }

    /// 返回整数值，并兼容无小数部分的浮点数。
    var intValue: Int? {
        switch self {
        case let .int(value):
            return value
        case let .double(value):
            return Int(value)
        default:
            return nil
        }
    }

    /// 返回浮点数值，并兼容整数。
    var doubleValue: Double? {
        switch self {
        case let .double(value):
            return value
        case let .int(value):
            return Double(value)
        default:
            return nil
        }
    }

    /// 宽容读取布尔值：兼容部分固件以 0/1 数值返回布尔属性。
    var looseBoolValue: Bool? {
        switch self {
        case let .bool(value):
            return value
        case let .int(value):
            return value != 0
        case let .double(value):
            return value != 0
        default:
            return nil
        }
    }
}

/// 旧版 Yeelight miIO 协议的纯逻辑解析（`get_prop` / `cron_*` 返回值）。
nonisolated enum MiIOLegacyProtocol {
    /// 解析 `get_prop ["power","bright","ct","delayoff"]` 返回的数组为台灯状态。
    /// 前三个值缺失或格式非法时返回 nil；第四个值缺失时视为未开启延时关灯。
    static func parseState(_ values: [JSONValue], profile: LightProfile) -> LightState? {
        guard values.count >= 3,
              let isOn = boolValue(values[0]),
              let brightness = intValue(values[1]),
              let temperature = intValue(values[2]) else {
            return nil
        }
        let range = profile.colorTemperatureRange
        var state = LightState(
            isOn: isOn,
            brightness: min(max(brightness, 1), 100),
            colorTemperature: min(max(temperature, range.lowerBound), range.upperBound)
        )
        if values.count >= 4 {
            let remain = delayRemaining(values[3])
            state.delayEnabled = remain > 0
            state.delayMinutes = remain > 0 ? remain : 30
            state.delayRemainMinutes = remain
        }
        return state
    }

    /// 解析 `get_prop ["delayoff"]` 返回的剩余分钟数。
    static func parseDelayState(_ values: [JSONValue]) -> (enabled: Bool, minutes: Int, remain: Int) {
        let remain = delayRemaining(values.first)
        return (remain > 0, remain > 0 ? remain : 30, remain)
    }

    /// 解析延时关灯剩余分钟数：非正数、空字符串或无法解析均视为未开启。
    static func delayRemaining(_ value: JSONValue?) -> Int {
        guard let minutes = intValue(value), minutes > 0 else { return 0 }
        return min(max(minutes, 1), 60)
    }

    /// 将旧版属性值解析为整数，兼容字符串（如 `"20"`）与数字。
    static func intValue(_ value: JSONValue?) -> Int? {
        switch value {
        case let .int(number):
            return number
        case let .double(number):
            return Int(number)
        case let .string(text):
            return Int(text.trimmingCharacters(in: .whitespacesAndNewlines))
        default:
            return nil
        }
    }

    /// 将旧版 `power` 值解析为布尔值：设备返回 `"on"` / `"off"`，同时兼容布尔与 0/1。
    static func boolValue(_ value: JSONValue?) -> Bool? {
        switch value {
        case let .bool(flag):
            return flag
        case let .int(number):
            return number != 0
        case let .double(number):
            return number != 0
        case let .string(text):
            switch text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "on", "true", "1":
                return true
            case "off", "false", "0":
                return false
            default:
                return nil
            }
        default:
            return nil
        }
    }

    /// 判断写命令响应是否为 `["ok"]`。
    static func isOK(_ values: [JSONValue]?) -> Bool {
        guard let first = values?.first, case let .string(text) = first else { return false }
        return text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "ok"
    }
}

/// miIO 属性请求参数（`get_properties` / `set_properties`）。
nonisolated struct MiIOPropertyParameter: Encodable, Sendable {
    let did: String
    let siid: Int
    let piid: Int
    let value: JSONValue?

    private enum CodingKeys: String, CodingKey {
        case did, siid, piid, value
    }

    /// 编码参数，并在读取属性时省略不存在的 value 字段。
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(did, forKey: .did)
        try container.encode(siid, forKey: .siid)
        try container.encode(piid, forKey: .piid)
        try container.encodeIfPresent(value, forKey: .value)
    }
}

/// miIO 设备端动作请求参数（`action` 方法）：使用 `aiid` 与 `in` 参数列表。
nonisolated struct MiIOActionParameter: Encodable, Sendable {
    let did: String
    let siid: Int
    let aiid: Int
    let input: [JSONValue]

    private enum CodingKeys: String, CodingKey {
        case did, siid, aiid
        case input = "in"
    }
}

/// miIO 命令请求体（参数类型可为属性参数或动作参数）。
nonisolated struct MiIORequest<Param: Encodable & Sendable>: Encodable, Sendable {
    let id: Int
    let method: String
    let params: [Param]
}

/// MIoT 单个属性响应。
nonisolated struct MiIOPropertyResult: Decodable, Sendable {
    let did: String?
    let siid: Int?
    let piid: Int?
    let code: Int?
    let value: JSONValue?
}

/// 旧版 miIO `cron_get` 返回的定时任务条目（`type` 固定为 0，表示延时关灯）。
nonisolated struct MiIOLegacyCronEntry: Decodable, Sendable, Equatable {
    let type: Int
    let delay: Int?
    let mix: Int?
}

/// miIO 错误响应。
nonisolated struct MiIOResponseError: Decodable, Sendable {
    let code: Int
    let message: String?
}

/// miIO 命令响应体。
nonisolated struct MiIOResponse: Decodable, Sendable {
    let id: Int?
    let result: [MiIOPropertyResult]?
    let deviceInfo: MiIODeviceInfo?
    let error: MiIOResponseError?
    /// 旧版 miIO（如 Yeelight `get_prop`）返回的字符串/数字数组。
    let legacyResult: [JSONValue]?
    /// 旧版 miIO `cron_get` 返回的定时任务条目。
    let cronResult: [MiIOLegacyCronEntry]?

    private enum CodingKeys: String, CodingKey {
        case id, result, error
    }

    /// `result` 在 `get_properties` 中为属性数组，在 `miIO.info` 中为对象，
    /// 在旧版 Yeelight 命令中为字符串/数字数组或 cron 条目数组，需要兼容多种结构。
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(Int.self, forKey: .id)
        error = try container.decodeIfPresent(MiIOResponseError.self, forKey: .error)
        if let cron = try? container.decodeIfPresent([MiIOLegacyCronEntry].self, forKey: .result), !cron.isEmpty {
            result = nil
            deviceInfo = nil
            legacyResult = nil
            cronResult = cron
        } else if let properties = try? container.decodeIfPresent([MiIOPropertyResult].self, forKey: .result) {
            result = properties
            deviceInfo = nil
            legacyResult = nil
            cronResult = nil
        } else if let info = try? container.decodeIfPresent(MiIODeviceInfo.self, forKey: .result) {
            result = nil
            deviceInfo = info
            legacyResult = nil
            cronResult = nil
        } else if let legacy = try? container.decodeIfPresent([JSONValue].self, forKey: .result) {
            result = nil
            deviceInfo = nil
            legacyResult = legacy
            cronResult = nil
        } else {
            result = nil
            deviceInfo = nil
            legacyResult = nil
            cronResult = nil
        }
    }
}

/// 握手返回的设备标识和时钟。
nonisolated struct MiIOHandshake: Sendable {
    let deviceID: UInt32
    let timestamp: UInt32
    let receivedAt: Date
}

/// miIO `miIO.info` 返回的设备基础信息。
nonisolated struct MiIODeviceInfo: Decodable, Sendable, Equatable {
    let model: String?
    let firmwareVersion: String?
    let hardwareVersion: String?

    private enum CodingKeys: String, CodingKey {
        case model
        case firmwareVersion = "fw_ver"
        case hardwareVersion = "hw_ver"
    }
}

/// 支持本地 miIO 控制的台灯型号映射。
nonisolated enum LightHardwareModel {
    static let supportedIdentifiers: Set<String> = [
        "yeelink.light.lamp1",    // 米家台灯
        "yeelink.light.lamp22",   // 米家智能显示器挂灯 1S
        "xiaomi.light.lamp38",    // 米家台灯2 清视版
    ]

    /// 判断是否为内置完整能力描述的型号。
    static func isBuiltInModel(_ identifier: String) -> Bool {
        switch normalize(identifier) {
        case "yeelink.light.lamp1", "xiaomi.light.lamp38", "yeelink.light.lamp22":
            return true
        default:
            return false
        }
    }

    /// 统一型号标识格式（去空白、转小写）。
    static func normalize(_ identifier: String) -> String {
        identifier.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// 根据设备上报型号返回界面展示名称；未内置型号展示由标识推导的简短名称。
    static func displayName(for identifier: String) -> String {
        let normalized = normalize(identifier)
        switch normalized {
        case "xiaomi.light.lamp38":
            return String(localized: "米家台灯2 清视版")
        case "yeelink.light.lamp1":
            return String(localized: "米家台灯")
        case "yeelink.light.lamp22":
            return String(localized: "挂灯 1S")
        case "":
            return String(localized: "米家台灯")
        default:
            let short = normalized.split(separator: ".").last.map(String.init) ?? normalized
            return String(localized: "米家台灯 \(short)")
        }
    }

    /// 根据型号返回色温范围、官方模式枚举与延时关灯属性定义。
    /// 规格来源：https://miot-spec.org/miot-spec-v2/instance?type=...
    /// 内置型号优先；其他型号先查本地 MIoT 规格缓存，再回退基础 light 服务默认值。
    static func profile(for identifier: String) -> LightProfile {
        let normalized = normalize(identifier)
        switch normalized {
        case "yeelink.light.lamp1":
            // 米家台灯：第一代 Yeelight 设备，局域网只响应旧版 miIO（get_prop / set_power / set_bright / set_ct_abx）。
            // MIoT 规格中的 mode、toggle 与 light-extension 需经米家云端，本地不可用；
            // 延时关灯通过 Yeelight 的 cron_add / cron_get / cron_del 命令实现。
            return LightProfile(
                colorTemperatureRange: 2_700...6_500,
                modeSiid: 2,
                modePiid: nil,
                modes: [],
                freeModeValue: nil,
                delay: nil,
                legacy: LightLegacyCapability(supportsDelayOff: true)
            )
        case "xiaomi.light.lamp38":
            return LightProfile(
                colorTemperatureRange: 2_700...5_100,
                modeSiid: 2,
                modePiid: 15,
                modes: [
                    LightModeOption(id: 0, title: String(localized: "自由调节")),
                    LightModeOption(id: 1, title: String(localized: "阅读")),
                    LightModeOption(id: 2, title: String(localized: "电脑")),
                    LightModeOption(id: 3, title: String(localized: "温馨")),
                    LightModeOption(id: 4, title: String(localized: "休闲")),
                    LightModeOption(id: 5, title: String(localized: "办公")),
                    LightModeOption(id: 6, title: String(localized: "娱乐")),
                ],
                freeModeValue: 0,
                delay: LightDelayCapability(
                    enableSiid: 4,
                    enablePiid: 1,
                    timeSiid: 4,
                    timePiid: 2,
                    remainSiid: 4,
                    remainPiid: 3
                ),
                gradientTime: LightGradientTimeCapability(
                    onSiid: 2,
                    onPiid: 13,
                    offSiid: 2,
                    offPiid: 14,
                    range: 0...5
                ),
                powerOnState: LightPowerOnStateCapability(
                    siid: 2,
                    piid: 12,
                    options: [
                        LightPowerOnStateOption(id: 0, title: String(localized: "断电记忆")),
                        LightPowerOnStateOption(id: 1, title: String(localized: "上电打开")),
                        LightPowerOnStateOption(id: 2, title: String(localized: "上电关闭")),
                    ]
                ),
                focusMode: LightFocusModeCapability(
                    siid: 5,
                    onPiid: 1,
                    focusTimePiid: 2,
                    restTimePiid: 3,
                    recycleNumberPiid: 4,
                    focusTimeRange: 1...90,
                    restTimeRange: 1...90,
                    recycleRange: 1...60
                ),
                actions: [
                    LightDeviceAction(id: "toggle", siid: 2, aiid: 1),
                    LightDeviceAction(id: "brightness-up", siid: 2, aiid: 2),
                    LightDeviceAction(id: "brightness-down", siid: 2, aiid: 3),
                    LightDeviceAction(id: "color-temperature-up", siid: 2, aiid: 4),
                    LightDeviceAction(id: "color-temperature-down", siid: 2, aiid: 5),
                ]
            )
        case "yeelink.light.lamp22":
            return LightProfile(
                colorTemperatureRange: 2_700...6_500,
                modeSiid: 2,
                modePiid: 5,
                modes: [
                    LightModeOption(id: 5, title: String(localized: "阅读")),
                    LightModeOption(id: 6, title: String(localized: "办公")),
                    LightModeOption(id: 7, title: String(localized: "休闲")),
                    LightModeOption(id: 8, title: String(localized: "温馨")),
                    LightModeOption(id: 9, title: String(localized: "电脑")),
                ],
                freeModeValue: nil,
                delay: LightDelayCapability(
                    enableSiid: 3,
                    enablePiid: 4,
                    timeSiid: 3,
                    timePiid: 2,
                    remainSiid: nil,
                    remainPiid: nil
                ),
                vendor: LightVendorCapability(
                    siid: 3,
                    saveStatePiid: 1,
                    doubleClick: LightDoubleClickCapability(
                        enableSiid: 3,
                        enablePiid: 6,
                        modeSiid: 3,
                        modePiid: 7,
                        pomodoroValue: 1,
                        delayOffValue: 2
                    ),
                    pomodoro: LightPomodoroCapability(
                        enableSiid: 3,
                        enablePiid: 18,
                        workSiid: 3,
                        workPiid: 16,
                        workRange: 1...60,
                        breakSiid: 3,
                        breakPiid: 17,
                        breakRange: 1...60
                    ),
                    customModes: [
                        LightCustomModeCapability(id: 1, brightnessSiid: 3, brightnessPiid: 19, temperatureSiid: 3, temperaturePiid: 20, brightnessRange: 1...100, temperatureRange: 2_700...6_500),
                        LightCustomModeCapability(id: 2, brightnessSiid: 3, brightnessPiid: 21, temperatureSiid: 3, temperaturePiid: 22, brightnessRange: 1...100, temperatureRange: 2_700...6_500),
                        LightCustomModeCapability(id: 3, brightnessSiid: 3, brightnessPiid: 23, temperatureSiid: 3, temperaturePiid: 24, brightnessRange: 1...100, temperatureRange: 2_700...6_500),
                        LightCustomModeCapability(id: 4, brightnessSiid: 3, brightnessPiid: 25, temperatureSiid: 3, temperaturePiid: 26, brightnessRange: 1...100, temperatureRange: 2_700...6_500),
                    ]
                )
            )
        default:
            if let dynamicProfile = MiIOSpecCache.shared.cachedProfile(for: normalized) {
                return dynamicProfile
            }
            return LightProfile(
                colorTemperatureRange: 2_700...6_500,
                modeSiid: 2,
                modePiid: nil,
                modes: [],
                freeModeValue: nil,
                delay: nil
            )
        }
    }
}
