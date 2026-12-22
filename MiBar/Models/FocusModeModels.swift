import Foundation

/// 本地专注模式的时长方案（专注分钟数 + 休息分钟数）。
nonisolated struct FocusModePlan: Identifiable, Sendable, Equatable {
    let id: Int
    let focusMinutes: Int
    let restMinutes: Int

    /// 菜单/按钮上的时长标题，如「25 分钟」。
    var durationTitle: String {
        String(localized: "\(focusMinutes) 分钟")
    }

    /// 说明文案，如「专注 25 分钟 · 休息 5 分钟」。
    var summary: String {
        String(localized: "专注 \(focusMinutes) 分钟 · 休息 \(restMinutes) 分钟")
    }
}

/// 专注/休息阶段联动的灯光参数（亮度百分比 + 色温 K）。
nonisolated struct FocusModeLighting: Sendable, Equatable {
    let brightness: Int
    let colorTemperature: Int

    /// 按台灯能力范围钳制亮度与色温。
    func clamped(colorTemperatureRange range: ClosedRange<Int>) -> FocusModeLighting {
        FocusModeLighting(
            brightness: min(max(brightness, 1), 100),
            colorTemperature: min(max(colorTemperature, range.lowerBound), range.upperBound)
        )
    }
}

/// 专注模式的纯逻辑策略：方案列表、灯光参数与倒计时格式化。
nonisolated enum FocusModePolicy {
    static let plans: [FocusModePlan] = [
        FocusModePlan(id: 15, focusMinutes: 15, restMinutes: 3),
        FocusModePlan(id: 25, focusMinutes: 25, restMinutes: 5),
        FocusModePlan(id: 45, focusMinutes: 45, restMinutes: 10),
        FocusModePlan(id: 60, focusMinutes: 60, restMinutes: 15),
        FocusModePlan(id: 90, focusMinutes: 90, restMinutes: 20),
    ]

    static let defaultPlanID = 25

    /// 专注阶段：高亮度 + 偏冷中性光，帮助集中注意力。
    static let focusLighting = FocusModeLighting(brightness: 90, colorTemperature: 5_000)
    /// 休息阶段：低亮度 + 暖光，放松眼睛。
    static let restLighting = FocusModeLighting(brightness: 35, colorTemperature: 3_000)

    static func plan(id: Int) -> FocusModePlan {
        if let plan = plans.first(where: { $0.id == id }) {
            return plan
        }
        return plans.first(where: { $0.id == defaultPlanID }) ?? plans[0]
    }

    /// 将秒数格式化为 mm:ss（向下取整到秒，最小 00:00）。
    static func formattedRemaining(seconds: Int) -> String {
        let clamped = max(0, seconds)
        return String(format: "%02d:%02d", clamped / 60, clamped % 60)
    }

    /// 剩余秒数换算为向上取整的分钟数（用于菜单栏摘要）。
    static func remainingMinutes(seconds: Int) -> Int {
        guard seconds > 0 else { return 0 }
        return Int(ceil(Double(seconds) / 60.0))
    }
}
