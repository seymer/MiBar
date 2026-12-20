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
}

/// 设备支持的灯光模式选项（对应 MIoT 的 mode 属性枚举）。
nonisolated struct LightModeOption: Identifiable, Sendable, Equatable {
    let id: Int
    let title: String
}

/// 延时关灯相关 MIoT 属性位置（不同型号属性编号不同）。
nonisolated struct LightDelayCapability: Sendable, Equatable {
    let enableSiid: Int
    let enablePiid: Int
    let timeSiid: Int
    let timePiid: Int
    let remainSiid: Int?
    let remainPiid: Int?
}

/// 开关灯渐变时间属性位置与取值范围（秒）。
nonisolated struct LightGradientTimeCapability: Sendable, Equatable {
    let onSiid: Int
    let onPiid: Int
    let offSiid: Int
    let offPiid: Int
    let range: ClosedRange<Double>
}

/// 上电默认状态选项。
nonisolated struct LightPowerOnStateOption: Identifiable, Sendable, Equatable {
    let id: Int
    let title: String
}

/// 上电默认状态属性位置与选项列表。
nonisolated struct LightPowerOnStateCapability: Sendable, Equatable {
    let siid: Int
    let piid: Int
    let options: [LightPowerOnStateOption]
}

/// 专注模式属性位置与取值范围。
nonisolated struct LightFocusModeCapability: Sendable, Equatable {
    let siid: Int
    let onPiid: Int
    let focusTimePiid: Int
    let restTimePiid: Int
    let recycleNumberPiid: Int
    let focusTimeRange: ClosedRange<Int>
    let restTimeRange: ClosedRange<Int>
    let recycleRange: ClosedRange<Int>
}

/// 设备端动作定义（miIO `action` 方法）。
nonisolated struct LightDeviceAction: Sendable, Equatable {
    let id: String
    let siid: Int
    let aiid: Int
}

/// 自定义模式（如 lamp22 的 My Mode 1–4）亮度/色温属性位置。
nonisolated struct LightCustomModeCapability: Identifiable, Sendable, Equatable {
    let id: Int
    let brightnessSiid: Int
    let brightnessPiid: Int
    let temperatureSiid: Int
    let temperaturePiid: Int
    let brightnessRange: ClosedRange<Int>
    let temperatureRange: ClosedRange<Int>
}

/// 设备端番茄钟属性位置与范围。
nonisolated struct LightPomodoroCapability: Sendable, Equatable {
    let enableSiid: Int
    let enablePiid: Int
    let workSiid: Int
    let workPiid: Int
    let workRange: ClosedRange<Int>
    let breakSiid: Int
    let breakPiid: Int
    let breakRange: ClosedRange<Int>
}

/// 双击行为配置（番茄钟 / 延时关灯）。
nonisolated struct LightDoubleClickCapability: Sendable, Equatable {
    let enableSiid: Int
    let enablePiid: Int
    let modeSiid: Int
    let modePiid: Int
    let pomodoroValue: Int
    let delayOffValue: Int
}

/// 型号 vendor 扩展能力（当前用于 lamp22）。
nonisolated struct LightVendorCapability: Sendable, Equatable {
    let siid: Int
    let saveStatePiid: Int?
    let doubleClick: LightDoubleClickCapability?
    let pomodoro: LightPomodoroCapability?
    let customModes: [LightCustomModeCapability]
}

/// 单个台灯型号的能力描述：色温范围、模式枚举、延时关灯与型号专属能力。
nonisolated struct LightProfile: Sendable, Equatable {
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

    var supportsModes: Bool {
        modePiid != nil && !modes.isEmpty
    }

    var supportsDelayOff: Bool {
        delay != nil
    }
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
}

/// 单个 MIoT 属性参数。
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

/// miIO 命令请求体。
nonisolated struct MiIORequest: Encodable, Sendable {
    let id: Int
    let method: String
    let params: [MiIOPropertyParameter]
}

/// MIoT 单个属性响应。
nonisolated struct MiIOPropertyResult: Decodable, Sendable {
    let did: String?
    let siid: Int?
    let piid: Int?
    let code: Int?
    let value: JSONValue?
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

    private enum CodingKeys: String, CodingKey {
        case id, result, error
    }

    /// `result` 在 `get_properties` 中为数组，在 `miIO.info` 中为对象，需要兼容两种结构。
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(Int.self, forKey: .id)
        error = try container.decodeIfPresent(MiIOResponseError.self, forKey: .error)
        if let properties = try? container.decodeIfPresent([MiIOPropertyResult].self, forKey: .result) {
            result = properties
            deviceInfo = nil
        } else if let info = try? container.decodeIfPresent(MiIODeviceInfo.self, forKey: .result) {
            result = nil
            deviceInfo = info
        } else {
            result = nil
            deviceInfo = nil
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
        "yeelink.light.lamp22",   // 米家智能显示器挂灯 1S
        "xiaomi.light.lamp38",    // 米家台灯2 清视版
    ]

    /// 根据设备上报型号返回界面展示名称。
    static func displayName(for identifier: String) -> String {
        switch identifier.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "xiaomi.light.lamp38":
            return "米家台灯2 清视版"
        case "yeelink.light.lamp22":
            return "挂灯 1S"
        default:
            return "米家台灯"
        }
    }

    /// 根据型号返回色温范围、官方模式枚举与延时关灯属性定义。
    /// 规格来源：https://miot-spec.org/miot-spec-v2/instance?type=...
    static func profile(for identifier: String) -> LightProfile {
        switch identifier.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "xiaomi.light.lamp38":
            return LightProfile(
                colorTemperatureRange: 2_700...5_100,
                modeSiid: 2,
                modePiid: 15,
                modes: [
                    LightModeOption(id: 0, title: "自由调节"),
                    LightModeOption(id: 1, title: "阅读"),
                    LightModeOption(id: 2, title: "电脑"),
                    LightModeOption(id: 3, title: "温馨"),
                    LightModeOption(id: 4, title: "休闲"),
                    LightModeOption(id: 5, title: "办公"),
                    LightModeOption(id: 6, title: "娱乐"),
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
                        LightPowerOnStateOption(id: 0, title: "断电记忆"),
                        LightPowerOnStateOption(id: 1, title: "上电打开"),
                        LightPowerOnStateOption(id: 2, title: "上电关闭"),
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
                    LightModeOption(id: 5, title: "阅读"),
                    LightModeOption(id: 6, title: "办公"),
                    LightModeOption(id: 7, title: "休闲"),
                    LightModeOption(id: 8, title: "温馨"),
                    LightModeOption(id: 9, title: "电脑"),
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
