import Foundation
import Observation
import os.log

/// 偏好同步状态（供设置页展示）。
nonisolated enum PreferencesSyncState: Equatable, Sendable {
    case disabled
    case unavailable
    case enabled(lastSyncedAt: Date?)
}

/// 偏好跨设备同步 Store：仅同步菜单栏偏好与全局快捷键，按时间戳 last-writer-wins 合并。
/// 本地自签名构建无 iCloud 能力时自动降级为不可用，不影响其他功能。
@MainActor
@Observable
final class PreferencesSyncStore {
    static let shared = PreferencesSyncStore()

    private static let logger = Logger(subsystem: "com.lujinping.MiBar", category: "PreferencesSync")
    private static let enabledKey = "preferencesSyncEnabled"
    private static let menuBarModifiedAtKey = "preferencesSync.menuBarModifiedAt"
    private static let hotKeyModifiedAtKey = "preferencesSync.hotKeyModifiedAt"

    private let service: PreferencesSyncService
    private let defaults: UserDefaults
    private let cloudAvailabilityProvider: () -> Bool

    private(set) var isEnabled: Bool
    private(set) var isCloudAvailable: Bool
    private(set) var lastSyncedAt: Date?
    private var localMenuBarModifiedAt: Date
    private var localHotKeyModifiedAt: Date

    init(
        service: PreferencesSyncService? = nil,
        defaults: UserDefaults = .standard,
        cloudAvailabilityProvider: @escaping () -> Bool = { FileManager.default.ubiquityIdentityToken != nil }
    ) {
        self.service = service ?? PreferencesSyncService.shared
        self.defaults = defaults
        self.cloudAvailabilityProvider = cloudAvailabilityProvider
        self.isEnabled = defaults.bool(forKey: Self.enabledKey)
        self.isCloudAvailable = cloudAvailabilityProvider()
        self.lastSyncedAt = nil
        self.localMenuBarModifiedAt = Date(timeIntervalSince1970: defaults.double(forKey: Self.menuBarModifiedAtKey))
        self.localHotKeyModifiedAt = Date(timeIntervalSince1970: defaults.double(forKey: Self.hotKeyModifiedAtKey))
        self.service.onExternalChange = { [weak self] in
            self?.handleExternalChange()
        }
    }

    var state: PreferencesSyncState {
        if !isCloudAvailable { return .unavailable }
        if !isEnabled { return .disabled }
        return .enabled(lastSyncedAt: lastSyncedAt)
    }

    /// 应用启动时调用：刷新可用性并在已开启且可用时先拉取远端变更。
    func start() {
        refreshAvailability()
        guard isEnabled, isCloudAvailable else { return }
        _ = service.synchronize()
        reconcileAllKeys()
    }

    func stop() {
        service.stop()
    }

    func refreshAvailability() {
        let available = cloudAvailabilityProvider()
        if available != isCloudAvailable {
            isCloudAvailable = available
        }
    }

    /// 用户切换同步开关；开启时立即与云端对账（远端较新则采用远端，否则上传本地）。
    func setEnabled(_ enabled: Bool) {
        guard enabled != isEnabled else { return }
        isEnabled = enabled
        defaults.set(enabled, forKey: Self.enabledKey)
        guard enabled, isCloudAvailable else { return }
        reconcileAllKeys()
    }

    /// 本地菜单栏偏好变化后写入云端记录。
    func pushMenuBarPreferences(_ preferences: MenuBarPreferences) {
        guard isEnabled, isCloudAvailable else { return }
        let now = nextTimestamp(after: localMenuBarModifiedAt)
        let record = PreferencesSyncRecord(value: preferences, modifiedAt: now)
        service.saveRecord(record, for: .menuBarPreferences)
        localMenuBarModifiedAt = now
        defaults.set(now.timeIntervalSince1970, forKey: Self.menuBarModifiedAtKey)
        finishSync()
    }

    /// 本地全局快捷键变化后写入云端记录。
    func pushHotKeyShortcut(_ shortcut: HotKeyShortcut) {
        guard isEnabled, isCloudAvailable else { return }
        let now = nextTimestamp(after: localHotKeyModifiedAt)
        let record = PreferencesSyncRecord(value: shortcut, modifiedAt: now)
        service.saveRecord(record, for: .hotKeyShortcut)
        localHotKeyModifiedAt = now
        defaults.set(now.timeIntervalSince1970, forKey: Self.hotKeyModifiedAtKey)
        finishSync()
    }

    /// 处理 iCloud 外部变更通知：按白名单逐键合并。
    func handleExternalChange() {
        guard isEnabled, isCloudAvailable else { return }
        reconcileAllKeys()
    }

    private func reconcileAllKeys() {
        reconcileMenuBarPreferences()
        reconcileHotKeyShortcut()
        finishSync()
    }

    private func reconcileMenuBarPreferences() {
        let localRecord = PreferencesSyncRecord(
            value: MenuBarPreferencesStore.shared.preferences,
            modifiedAt: localMenuBarModifiedAt
        )
        let remoteRecord = service.loadRecord(MenuBarPreferences.self, for: .menuBarPreferences)
        let resolved = PreferencesSyncPolicy.resolve(local: localRecord, remote: remoteRecord)
        switch resolved.source {
        case .remote:
            guard let remote = resolved.record else { return }
            MenuBarPreferencesStore.shared.applySynced(remote.value)
            localMenuBarModifiedAt = remote.modifiedAt
            defaults.set(remote.modifiedAt.timeIntervalSince1970, forKey: Self.menuBarModifiedAtKey)
        case .local:
            guard let local = resolved.record else { return }
            let now = nextTimestamp(after: localMenuBarModifiedAt)
            let record = PreferencesSyncRecord(value: local.value, modifiedAt: now)
            service.saveRecord(record, for: .menuBarPreferences)
            localMenuBarModifiedAt = now
            defaults.set(now.timeIntervalSince1970, forKey: Self.menuBarModifiedAtKey)
        case .none:
            break
        }
    }

    private func reconcileHotKeyShortcut() {
        let localRecord = PreferencesSyncRecord(
            value: HotKeyCenter.shared.shortcut,
            modifiedAt: localHotKeyModifiedAt
        )
        let remoteRecord = service.loadRecord(HotKeyShortcut.self, for: .hotKeyShortcut)
        let resolved = PreferencesSyncPolicy.resolve(local: localRecord, remote: remoteRecord)
        switch resolved.source {
        case .remote:
            guard let remote = resolved.record else { return }
            if HotKeyCenter.shared.applySyncedShortcut(remote.value) {
                localHotKeyModifiedAt = remote.modifiedAt
                defaults.set(remote.modifiedAt.timeIntervalSince1970, forKey: Self.hotKeyModifiedAtKey)
            } else {
                // 远端快捷键在当前设备被占用：保留本地快捷键并回写，避免两端反复覆盖。
                Self.logger.warning("⚠️ [PreferencesSync] 远端快捷键 \(remote.value.displayString, privacy: .public) 注册失败，保留本地快捷键")
                pushLocalHotKeyShortcut()
            }
        case .local:
            pushLocalHotKeyShortcut()
        case .none:
            break
        }
    }

    private func pushLocalHotKeyShortcut() {
        let now = nextTimestamp(after: localHotKeyModifiedAt)
        let record = PreferencesSyncRecord(value: HotKeyCenter.shared.shortcut, modifiedAt: now)
        service.saveRecord(record, for: .hotKeyShortcut)
        localHotKeyModifiedAt = now
        defaults.set(now.timeIntervalSince1970, forKey: Self.hotKeyModifiedAtKey)
    }

    private func nextTimestamp(after previous: Date) -> Date {
        let now = Date()
        return now > previous ? now : previous.addingTimeInterval(0.001)
    }

    private func finishSync() {
        if service.synchronize() {
            lastSyncedAt = Date()
        }
    }
}
