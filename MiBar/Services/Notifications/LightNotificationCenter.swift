import Foundation
import os.log
import UserNotifications

private nonisolated let notificationLogger = Logger(subsystem: "MiBar", category: "LightNotificationCenter")

/// 延时关灯本地通知调度器：结束前 1 分钟提醒，取消延时或提前关灯时撤销。
@MainActor
final class LightNotificationCenter: NSObject, UNUserNotificationCenterDelegate {
    static let shared = LightNotificationCenter()

    /// 延时关灯提醒通知标识，重复预约会替换同一条待发通知。
    static let delayOffReminderIdentifier = "com.lujinping.MiBar.delay-off-reminder"
    /// 专注模式阶段提醒通知标识，新阶段提醒会替换上一条。
    static let focusPhaseNotificationIdentifier = "com.lujinping.MiBar.focus-phase"

    private let center = UNUserNotificationCenter.current()
    private var isRequestingAuthorization = false

    private override init() {
        super.init()
        center.delegate = self
    }

    /// 预约（或替换）延时关灯提醒；剩余 ≤ 1 分钟时只撤销旧提醒。
    func scheduleDelayOffReminder(remainingMinutes: Int) {
        cancelDelayOffReminder()
        guard let delay = DelayOffReminderPolicy.reminderDelay(forRemainingMinutes: remainingMinutes),
              let contentText = DelayOffReminderPolicy.reminderContent(forRemainingMinutes: remainingMinutes) else {
            return
        }
        let content = UNMutableNotificationContent()
        content.title = contentText.title
        content.body = contentText.body
        content.sound = .default

        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(delay, 1), repeats: false)
        let request = UNNotificationRequest(
            identifier: Self.delayOffReminderIdentifier,
            content: content,
            trigger: trigger
        )
        Task { @MainActor in
            guard await self.ensureAuthorization() else {
                notificationLogger.info("🔔 [Notification] 未获得通知权限，跳过延时关灯提醒")
                return
            }
            do {
                try await self.center.add(request)
                notificationLogger.info("🔔 [Notification] 已预约延时关灯提醒: \(Int(delay), privacy: .public) 秒后")
            } catch {
                notificationLogger.warning("⚠️ [Notification] 预约延时关灯提醒失败: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// 撤销待发送与已送达的延时关灯提醒。
    func cancelDelayOffReminder() {
        let identifiers = [Self.delayOffReminderIdentifier]
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
        center.removeDeliveredNotifications(withIdentifiers: identifiers)
    }

    /// 立即发送专注模式阶段提醒（专注结束 / 休息结束）。
    func sendFocusNotification(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(
            identifier: Self.focusPhaseNotificationIdentifier,
            content: content,
            trigger: nil
        )
        Task { @MainActor in
            guard await self.ensureAuthorization() else {
                notificationLogger.info("🔔 [Notification] 未获得通知权限，跳过专注模式提醒")
                return
            }
            do {
                try await self.center.add(request)
                notificationLogger.info("🔔 [Notification] 已发送专注模式提醒: \(title, privacy: .public)")
            } catch {
                notificationLogger.warning("⚠️ [Notification] 发送专注模式提醒失败: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// 首次预约时按需请求通知权限；用户拒绝后不再重复弹窗。
    private func ensureAuthorization() async -> Bool {
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            return true
        case .denied:
            return false
        case .notDetermined:
            guard !isRequestingAuthorization else { return false }
            isRequestingAuthorization = true
            defer { isRequestingAuthorization = false }
            do {
                return try await center.requestAuthorization(options: [.alert, .sound])
            } catch {
                notificationLogger.warning("⚠️ [Notification] 请求通知权限失败: \(error.localizedDescription, privacy: .public)")
                return false
            }
        @unknown default:
            return false
        }
    }

    /// 菜单栏应用处于前台（打开面板）时也展示横幅提醒。
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }
}
