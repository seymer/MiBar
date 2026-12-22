import Foundation

/// 面向分组的统一控制命令。
nonisolated enum LampGroupCommand: Equatable, Sendable {
    case power(Bool)
    case brightness(Int)
    case colorTemperature(Int)
    case mode(Int)
    case delayOff(minutes: Int)
    case cancelDelayOff
}

/// 分组命令规划输入：每盏灯的能力与当前开关状态。
nonisolated struct LampGroupTarget: Equatable, Sendable {
    let lampID: UUID
    let profile: LightProfile
    let isOn: Bool

    init(lampID: UUID, profile: LightProfile, isOn: Bool) {
        self.lampID = lampID
        self.profile = profile
        self.isOn = isOn
    }
}

/// 单盏灯实际需要下发的命令（已按该灯能力裁剪/钳制）。
nonisolated struct LampGroupPlan: Equatable, Sendable {
    let lampID: UUID
    let command: LampGroupCommand

    init(lampID: UUID, command: LampGroupCommand) {
        self.lampID = lampID
        self.command = command
    }
}

/// 分组命令执行汇总：成功、失败与被能力裁剪跳过的台灯。
nonisolated struct LampGroupExecutionSummary: Equatable, Sendable {
    var succeeded: [UUID] = []
    var failed: [UUID] = []
    var skipped: [UUID] = []

    init(succeeded: [UUID] = [], failed: [UUID] = [], skipped: [UUID] = []) {
        self.succeeded = succeeded
        self.failed = failed
        self.skipped = skipped
    }

    var total: Int { succeeded.count + failed.count + skipped.count }
    var hasPartialFailure: Bool { !failed.isEmpty }

    mutating func record(lampID: UUID, success: Bool) {
        if success {
            if !succeeded.contains(lampID) { succeeded.append(lampID) }
        } else if !failed.contains(lampID) {
            failed.append(lampID)
        }
    }

    mutating func recordSkipped(lampID: UUID) {
        if !skipped.contains(lampID) { skipped.append(lampID) }
    }
}

/// 分组命令纯逻辑规划：按各灯 LightProfile 能力裁剪命令。
/// - 开关：所有灯都支持；
/// - 亮度：统一钳制到 1...100；
/// - 色温：按各灯支持范围 clamp；
/// - 模式：仅向支持该模式的灯下发；
/// - 延时关灯：仅向支持延时且当前开启的灯下发，取消延时仅向支持延时的灯下发。
nonisolated enum LampGroupCommandPlanner {
    static func plan(command: LampGroupCommand, targets: [LampGroupTarget]) -> [LampGroupPlan] {
        targets.compactMap { target in
            switch command {
            case .power:
                return LampGroupPlan(lampID: target.lampID, command: command)
            case .brightness(let value):
                let clamped = min(max(value, 1), 100)
                return LampGroupPlan(lampID: target.lampID, command: .brightness(clamped))
            case .colorTemperature(let value):
                let range = target.profile.colorTemperatureRange
                let clamped = min(max(value, range.lowerBound), range.upperBound)
                return LampGroupPlan(lampID: target.lampID, command: .colorTemperature(clamped))
            case .mode(let modeID):
                guard target.profile.sceneOptions.contains(where: { $0.id == modeID }) else { return nil }
                return LampGroupPlan(lampID: target.lampID, command: .mode(modeID))
            case .delayOff(let minutes):
                guard target.profile.supportsDelayOff, target.isOn else { return nil }
                let clamped = min(max(minutes, 1), 60)
                return LampGroupPlan(lampID: target.lampID, command: .delayOff(minutes: clamped))
            case .cancelDelayOff:
                guard target.profile.supportsDelayOff else { return nil }
                return LampGroupPlan(lampID: target.lampID, command: .cancelDelayOff)
            }
        }
    }

    /// 计算被跳过（能力不支持）的台灯 ID 列表。
    static func skippedLampIDs(command: LampGroupCommand, targets: [LampGroupTarget]) -> [UUID] {
        let planned = Set(plan(command: command, targets: targets).map(\.lampID))
        return targets.map(\.lampID).filter { !planned.contains($0) }
    }
}
