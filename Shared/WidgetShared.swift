import Foundation

/// 主应用与小组件扩展共享的 App Group 常量。
nonisolated enum MiBarWidgetShared {
    /// 小组件扩展的 bundle identifier（用于校验待办命令来源）。
    static let widgetBundleID = "com.lujinping.MiBar.Widget"

    /// 主应用与小组件共用的偏好域标识。
    /// 本地自签名构建无法使用需要描述文件的 App Groups，因此两端通过
    /// `temporary-exception.shared-preference` 临时例外读写同一个偏好域。
    static let sharedSuiteName = "com.lujinping.MiBar.shared"
    static let snapshotKey = "widgetSnapshot"
    static let pendingCommandKey = "widgetPendingCommand"
}

/// 写入 App Group 的台灯 / 温湿度计状态快照，供小组件展示。
/// 仅包含展示所需的非敏感字段，绝不包含 Token、BindKey 或设备 IP。
nonisolated struct WidgetSnapshot: Codable, Equatable, Sendable {
    var lampConfigured: Bool
    var lampName: String
    var lampIsOn: Bool
    var brightness: Int
    var colorTemperature: Int
    var thermometerConfigured: Bool
    var thermometerName: String?
    var temperature: Double?
    var humidity: Double?
    var battery: Int?
    /// 除当前台灯外，其余处于开启状态的台灯数量（nil/0 表示没有）。
    var otherOnCount: Int?
    var updatedAt: Date

    init(
        lampConfigured: Bool = false,
        lampName: String = "",
        lampIsOn: Bool = false,
        brightness: Int = 50,
        colorTemperature: Int = 4_000,
        thermometerConfigured: Bool = false,
        thermometerName: String? = nil,
        temperature: Double? = nil,
        humidity: Double? = nil,
        battery: Int? = nil,
        otherOnCount: Int? = nil,
        updatedAt: Date = Date()
    ) {
        self.lampConfigured = lampConfigured
        self.lampName = lampName
        self.lampIsOn = lampIsOn
        self.brightness = brightness
        self.colorTemperature = colorTemperature
        self.thermometerConfigured = thermometerConfigured
        self.thermometerName = thermometerName
        self.temperature = temperature
        self.humidity = humidity
        self.battery = battery
        self.otherOnCount = otherOnCount
        self.updatedAt = updatedAt
    }

    /// 比较展示内容是否一致（忽略时间戳），避免重复写入与刷新小组件。
    func hasSameContent(as other: WidgetSnapshot) -> Bool {
        lampConfigured == other.lampConfigured
            && lampName == other.lampName
            && lampIsOn == other.lampIsOn
            && brightness == other.brightness
            && colorTemperature == other.colorTemperature
            && thermometerConfigured == other.thermometerConfigured
            && thermometerName == other.thermometerName
            && temperature == other.temperature
            && humidity == other.humidity
            && battery == other.battery
            && otherOnCount == other.otherOnCount
    }
}

/// 小组件交互写入、由主应用轮询执行的待办命令。
nonisolated struct WidgetPendingCommand: Codable, Equatable, Sendable {
    enum Action: String, Codable, Sendable {
        case togglePower
    }

    let id: UUID
    let action: Action
    let createdAt: Date
    /// 写入命令的小组件 bundle identifier，用于校验命令来源
    /// （临时 shared-preference 域无跨 App 访问控制，需通过来源校验降低风险）。
    var sourceBundleID: String

    init(
        id: UUID = UUID(),
        action: Action,
        createdAt: Date = Date(),
        sourceBundleID: String = Bundle.main.bundleIdentifier ?? MiBarWidgetShared.widgetBundleID
    ) {
        self.id = id
        self.action = action
        self.createdAt = createdAt
        self.sourceBundleID = sourceBundleID
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case action
        case createdAt
        case sourceBundleID
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        action = try container.decodeIfPresent(Action.self, forKey: .action) ?? .togglePower
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        sourceBundleID = try container.decodeIfPresent(String.self, forKey: .sourceBundleID) ?? ""
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(action, forKey: .action)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(sourceBundleID, forKey: .sourceBundleID)
    }
}

/// 主应用消费小组件命令前的校验策略（纯逻辑，便于测试）。
nonisolated enum WidgetCommandPolicy {
    /// 超过该年龄的命令视为过期，避免网络/休眠后执行陈旧操作。
    static let maxCommandAge: TimeInterval = 30

    enum Decision: Equatable, Sendable {
        case execute
        case dropExpired
        case dropUntrustedSource
    }

    static func decision(
        for command: WidgetPendingCommand,
        now: Date = Date(),
        expectedSourceBundleID: String = MiBarWidgetShared.widgetBundleID
    ) -> Decision {
        guard now.timeIntervalSince(command.createdAt) < maxCommandAge else {
            return .dropExpired
        }
        guard command.sourceBundleID == expectedSourceBundleID else {
            return .dropUntrustedSource
        }
        return .execute
    }
}

/// 主应用与小组件共享存储封装：主应用写入快照、读取并消费命令；小组件读取快照、写入命令。
nonisolated struct WidgetSharedStore: Sendable {
    static let shared = WidgetSharedStore()

    let suiteName: String

    init(suiteName: String = MiBarWidgetShared.sharedSuiteName) {
        self.suiteName = suiteName
    }

    private var defaults: UserDefaults? {
        UserDefaults(suiteName: suiteName)
    }

    func loadSnapshot() -> WidgetSnapshot? {
        guard let data = defaults?.data(forKey: MiBarWidgetShared.snapshotKey) else { return nil }
        return try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
    }

    func saveSnapshot(_ snapshot: WidgetSnapshot) {
        guard let defaults, let data = try? JSONEncoder().encode(snapshot) else { return }
        defaults.set(data, forKey: MiBarWidgetShared.snapshotKey)
        defaults.synchronize()
    }

    func enqueueCommand(_ command: WidgetPendingCommand) {
        guard let defaults, let data = try? JSONEncoder().encode(command) else { return }
        defaults.set(data, forKey: MiBarWidgetShared.pendingCommandKey)
        defaults.synchronize()
    }

    /// 读取并清除待办命令，确保同一命令只执行一次。
    func takePendingCommand() -> WidgetPendingCommand? {
        guard let defaults, let data = defaults.data(forKey: MiBarWidgetShared.pendingCommandKey) else { return nil }
        defaults.removeObject(forKey: MiBarWidgetShared.pendingCommandKey)
        defaults.synchronize()
        return try? JSONDecoder().decode(WidgetPendingCommand.self, from: data)
    }
}
