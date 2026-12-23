import Foundation

/// 菜单栏图标样式（均为 SF Symbols，开灯用 fill 变体，关灯用空心变体）。
nonisolated enum MenuBarIconStyle: String, Codable, Sendable, CaseIterable, Identifiable {
    case bulb
    case circleBulb
    case led
    case deskLamp
    case tableLamp

    var id: String { rawValue }

    var title: String {
        switch self {
        case .bulb: return String(localized: "灯泡")
        case .circleBulb: return String(localized: "圆环灯泡")
        case .led: return String(localized: "LED 灯泡")
        case .deskLamp: return String(localized: "台灯")
        case .tableLamp: return String(localized: "圆罩台灯")
        }
    }

    /// 开灯状态使用的 SF Symbol（fill 变体，按开灯配色烘焙）。
    var onSymbolName: String {
        switch self {
        case .bulb: return "lightbulb.fill"
        case .circleBulb: return "lightbulb.circle.fill"
        case .led: return "lightbulb.led.fill"
        case .deskLamp: return "lamp.desk.fill"
        case .tableLamp: return "lamp.table.fill"
        }
    }

    /// 关灯状态使用的 SF Symbol（template，随菜单栏明暗自适应）。
    var offSymbolName: String {
        switch self {
        case .bulb: return "lightbulb"
        case .circleBulb: return "lightbulb.circle"
        case .led: return "lightbulb.led"
        case .deskLamp: return "lamp.desk"
        case .tableLamp: return "lamp.table"
        }
    }

    /// 菜单栏图标字号。SF Symbols 默认 13pt 时圆环符号外径只有 13pt，且细环 + 小灯泡的视觉重量
    /// 远小于实心灯泡 / 台灯（约 15pt 高）；放大到 19pt 外径，抵消半透明光晕带来的视觉收缩，与其他样式等大。
    var symbolPointSize: CGFloat {
        switch self {
        case .circleBulb: return 19
        case .bulb, .led, .deskLamp, .tableLamp: return 13
        }
    }

    /// 兼容旧偏好：已移除的 `bar` / `dot` 等未知样式回退为默认灯泡，避免整份偏好解码失败。
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        self = MenuBarIconStyle(rawValue: raw) ?? .bulb
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

/// 开灯时的菜单栏图标配色。
nonisolated enum MenuBarActiveColor: String, Codable, Sendable, CaseIterable, Identifiable {
    case warm
    case amber
    case blue
    case green
    case coral
    case purple
    case pink

    var id: String { rawValue }

    var title: String {
        switch self {
        case .warm: return String(localized: "暖黄")
        case .amber: return String(localized: "琥珀")
        case .blue: return String(localized: "天蓝")
        case .green: return String(localized: "薄荷")
        case .coral: return String(localized: "珊瑚")
        case .purple: return String(localized: "紫罗兰")
        case .pink: return String(localized: "樱花")
        }
    }
}

/// 菜单栏温湿度摘要格式。
nonisolated enum ThermometerMenuBarFormat: String, Codable, Sendable, CaseIterable, Identifiable {
    case both
    case temperature
    case humidity

    var id: String { rawValue }

    var title: String {
        switch self {
        case .both: return String(localized: "温湿度")
        case .temperature: return String(localized: "温度")
        case .humidity: return String(localized: "湿度")
        }
    }
}

/// 菜单栏显示偏好（本地持久化，不参与云端同步）。
nonisolated struct MenuBarPreferences: Codable, Sendable, Equatable {
    var iconStyle: MenuBarIconStyle = .bulb
    var activeColor: MenuBarActiveColor = .warm
    var thermometerFormat: ThermometerMenuBarFormat = .both
    /// 延时关灯开启时是否在菜单栏显示剩余分钟。
    var showDelayCountdown = false
    /// 左键单击菜单栏图标是否直接开关当前台灯；关闭时左键打开面板。
    var clickToTogglePower = true

    init(
        iconStyle: MenuBarIconStyle = .bulb,
        activeColor: MenuBarActiveColor = .warm,
        thermometerFormat: ThermometerMenuBarFormat = .both,
        showDelayCountdown: Bool = false,
        clickToTogglePower: Bool = true
    ) {
        self.iconStyle = iconStyle
        self.activeColor = activeColor
        self.thermometerFormat = thermometerFormat
        self.showDelayCountdown = showDelayCountdown
        self.clickToTogglePower = clickToTogglePower
    }

    /// 兼容后续新增字段：缺失字段使用默认值，避免旧偏好无法解码。
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        iconStyle = try container.decodeIfPresent(MenuBarIconStyle.self, forKey: .iconStyle) ?? .bulb
        activeColor = try container.decodeIfPresent(MenuBarActiveColor.self, forKey: .activeColor) ?? .warm
        thermometerFormat = try container.decodeIfPresent(ThermometerMenuBarFormat.self, forKey: .thermometerFormat) ?? .both
        showDelayCountdown = try container.decodeIfPresent(Bool.self, forKey: .showDelayCountdown) ?? false
        clickToTogglePower = try container.decodeIfPresent(Bool.self, forKey: .clickToTogglePower) ?? true
    }
}

extension ThermometerReading {
    /// 按用户偏好格式生成菜单栏紧凑摘要；所选指标无数据时返回空字符串。
    func menuBarSummary(format: ThermometerMenuBarFormat) -> String {
        switch format {
        case .both:
            return menuBarSummary
        case .temperature:
            return temperature != nil ? temperatureString : ""
        case .humidity:
            return humidity != nil ? humidityString : ""
        }
    }
}
