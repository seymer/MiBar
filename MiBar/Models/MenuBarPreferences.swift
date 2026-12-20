import Foundation

/// 菜单栏图标样式。
nonisolated enum MenuBarIconStyle: String, Codable, Sendable, CaseIterable, Identifiable {
    case bulb
    case bar
    case dot

    var id: String { rawValue }

    var title: String {
        switch self {
        case .bulb: return String(localized: "灯泡")
        case .bar: return String(localized: "灯条")
        case .dot: return String(localized: "圆点")
        }
    }

    /// 开灯状态使用的 SF Symbol。
    var onSymbolName: String {
        switch self {
        case .bulb: return "lightbulb.fill"
        case .bar: return "capsule.fill"
        case .dot: return "circle.fill"
        }
    }

    /// 关灯状态使用的 SF Symbol（template，随菜单栏明暗自适应）。
    var offSymbolName: String {
        switch self {
        case .bulb: return "lightbulb"
        case .bar: return "capsule"
        case .dot: return "circle"
        }
    }
}

/// 开灯时的菜单栏图标配色。
nonisolated enum MenuBarActiveColor: String, Codable, Sendable, CaseIterable, Identifiable {
    case warm
    case amber
    case blue
    case green

    var id: String { rawValue }

    var title: String {
        switch self {
        case .warm: return String(localized: "暖黄")
        case .amber: return String(localized: "琥珀")
        case .blue: return String(localized: "天蓝")
        case .green: return String(localized: "薄荷")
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

    init(
        iconStyle: MenuBarIconStyle = .bulb,
        activeColor: MenuBarActiveColor = .warm,
        thermometerFormat: ThermometerMenuBarFormat = .both,
        showDelayCountdown: Bool = false
    ) {
        self.iconStyle = iconStyle
        self.activeColor = activeColor
        self.thermometerFormat = thermometerFormat
        self.showDelayCountdown = showDelayCountdown
    }

    /// 兼容后续新增字段：缺失字段使用默认值，避免旧偏好无法解码。
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        iconStyle = try container.decodeIfPresent(MenuBarIconStyle.self, forKey: .iconStyle) ?? .bulb
        activeColor = try container.decodeIfPresent(MenuBarActiveColor.self, forKey: .activeColor) ?? .warm
        thermometerFormat = try container.decodeIfPresent(ThermometerMenuBarFormat.self, forKey: .thermometerFormat) ?? .both
        showDelayCountdown = try container.decodeIfPresent(Bool.self, forKey: .showDelayCountdown) ?? false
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
