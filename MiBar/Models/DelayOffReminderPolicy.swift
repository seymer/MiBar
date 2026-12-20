import Foundation

/// 延时关灯本地通知的纯逻辑策略：结束前 1 分钟提醒。
nonisolated enum DelayOffReminderPolicy {
    /// 提醒提前量（结束前 1 分钟）。
    static let leadTime: TimeInterval = 60

    /// 根据剩余分钟数计算提醒触发间隔；剩余不足或等于 1 分钟时返回 nil（无需预约）。
    static func reminderDelay(forRemainingMinutes minutes: Int) -> TimeInterval? {
        guard minutes > 1 else { return nil }
        return TimeInterval(minutes - 1) * 60
    }

    /// 提醒通知标题。
    static let reminderTitle = String(localized: "台灯即将自动关闭")

    /// 提醒通知正文。
    static let reminderBody = String(localized: "延时关灯将在 1 分钟后结束")

    /// 根据剩余分钟数生成提醒文案；无需预约时返回 nil。
    static func reminderContent(forRemainingMinutes minutes: Int) -> (title: String, body: String)? {
        guard reminderDelay(forRemainingMinutes: minutes) != nil else { return nil }
        return (reminderTitle, reminderBody)
    }
}
