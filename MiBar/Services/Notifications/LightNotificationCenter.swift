import Foundation
import os.log
import UserNotifications

private nonisolated let notificationLogger = Logger(subsystem: "MiBar", category: "LightNotificationCenter")

/// 延时关灯本地通知调度器：结束前 1 分钟提醒，取消延时或提前关灯时撤销。
@MainActor
final class LightNotificationCenter: NSObject, UNUserNotificationCenterDelegate {
    static let shared = LightNotificationCenter()

    /// 旧版所有台灯共用的延时关灯提醒标识，升级后清理一次。
    static let legacyDelayOffReminderIdentifier = "com.lujinping.MiBar.delay-off-reminder"
    /// 专注模式阶段提醒通知标识，新阶段提醒会替换上一条。
    static let focusPhaseNotificationIdentifier = "com.lujinping.MiBar.focus-phase"

    /// 每盏台灯独立的延时提醒标识，避免多灯互相覆盖或误删。
    nonisolated static func delayOffReminderIdentifier(for lampID: UUID) -> String {
        "com.lujinping.MiBar.delay-off-reminder.\(lampID.uuidString)"
    }

    private let center = UNUserNotificationCenter.current()
    private var authorizationTask: Task<Bool, Never>?
    /// 每盏灯当前预约任务与代数：取消时递增代数并 cancel，避免等待授权期间后到的 add 复活提醒。
    private var reminderTasks: [UUID: Task<Void, Never>] = [:]
    private var reminderGenerations: [UUID: Int] = [:]

    private override init() {
        super.init()
        center.delegate = self
        let legacyIdentifiers = [Self.legacyDelayOffReminderIdentifier]
        center.removePendingNotificationRequests(withIdentifiers: legacyIdentifiers)
        center.removeDeliveredNotifications(withIdentifiers: legacyIdentifiers)
    }

    /// 预约（或替换）指定台灯的延时关灯提醒；剩余 ≤ 1 分钟时只撤销旧提醒。
    func scheduleDelayOffReminder(lampID: UUID, remainingMinutes: Int) {
        cancelDelayOffReminder(lampID: lampID)
        guard let delay = DelayOffReminderPolicy.reminderDelay(forRemainingMinutes: remainingMinutes),
              let contentText = DelayOffReminderPolicy.reminderContent(forRemainingMinutes: remainingMinutes) else {
            return
        }
        let content = UNMutableNotificationContent()
        content.title = contentText.title
        content.body = contentText.body
        content.sound = .default

        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(delay, 1), repeats: false)
        let identifier = Self.delayOffReminderIdentifier(for: lampID)
        let request = UNNotificationRequest(
            identifier: identifier,
            content: content,
            trigger: trigger
        )
        let generation = nextReminderGeneration(for: lampID)
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            let authorized = await self.ensureAuthorization()
            guard !Task.isCancelled, self.reminderGenerations[lampID] == generation else { return }
            guard authorized else {
                notificationLogger.info("🔔 [Notification] 未获得通知权限，跳过延时关灯提醒")
                return
            }
            do {
                try await self.center.add(request)
                guard !Task.isCancelled, self.reminderGenerations[lampID] == generation else {
                    self.center.removePendingNotificationRequests(withIdentifiers: [identifier])
                    return
                }
                notificationLogger.info("🔔 [Notification] 已预约延时关灯提醒: \(Int(delay), privacy: .public) 秒后")
            } catch {
                notificationLogger.warning("⚠️ [Notification] 预约延时关灯提醒失败: \(error.localizedDescription, privacy: .public)")
            }
        }
        reminderTasks[lampID] = task
    }

    /// 撤销指定台灯的待发送与已送达延时关灯提醒，并作废仍在等待授权的预约任务。
    func cancelDelayOffReminder(lampID: UUID) {
        _ = nextReminderGeneration(for: lampID)
        reminderTasks[lampID]?.cancel()
        reminderTasks[lampID] = nil
        let identifiers = [Self.delayOffReminderIdentifier(for: lampID)]
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
        center.removeDeliveredNotifications(withIdentifiers: identifiers)
    }

    @discardableResult
    private func nextReminderGeneration(for lampID: UUID) -> Int {
        let next = (reminderGenerations[lampID] ?? 0) + 1
        reminderGenerations[lampID] = next
        return next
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
            if let authorizationTask {
                return await authorizationTask.value
            }
            let task = Task { @MainActor [center] in
                do {
                    return try await center.requestAuthorization(options: [.alert, .sound])
                } catch {
                    notificationLogger.warning("⚠️ [Notification] 请求通知权限失败: \(error.localizedDescription, privacy: .public)")
                    return false
                }
            }
            authorizationTask = task
            let granted = await task.value
            authorizationTask = nil
            return granted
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
