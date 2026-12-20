import Foundation
import Observation

/// 全局快捷键中心：持久化用户配置、注册 Carbon 热键并暴露注册状态给界面。
@MainActor
@Observable
final class HotKeyCenter {
    static let shared = HotKeyCenter()

    private(set) var shortcut: HotKeyShortcut
    private(set) var isRegistered = false
    private(set) var registrationFailed = false
    /// 录制新快捷键期间为 true，避免面板内其他键盘快捷键抢占事件。
    var isRecording = false

    private var hotKey: GlobalHotKey?
    private var action: (() -> Void)?

    private init() {
        shortcut = LocalConfigStore.readHotKeyShortcut()
    }

    /// 绑定触发动作并注册当前快捷键。
    func configure(action: @escaping () -> Void) {
        self.action = action
        if hotKey == nil {
            hotKey = GlobalHotKey { [weak self] in
                self?.action?()
            }
        }
        registrationFailed = !apply(shortcut)
    }

    /// 尝试应用新快捷键；注册失败时回滚到原快捷键并返回 false。
    @discardableResult
    func updateShortcut(_ newShortcut: HotKeyShortcut) -> Bool {
        guard newShortcut != shortcut else { return true }
        let previous = shortcut
        if apply(newShortcut) {
            shortcut = newShortcut
            LocalConfigStore.saveHotKeyShortcut(newShortcut)
            registrationFailed = false
            PreferencesSyncStore.shared.pushHotKeyShortcut(newShortcut)
            return true
        }
        // 新组合被占用或无效：恢复原快捷键，并保留失败标记提示用户。
        _ = apply(previous)
        registrationFailed = true
        return false
    }

    /// 应用来自 iCloud 的远端快捷键：注册成功才更新本地，不触发云端回写。
    @discardableResult
    func applySyncedShortcut(_ newShortcut: HotKeyShortcut) -> Bool {
        guard newShortcut != shortcut else { return true }
        let previous = shortcut
        if apply(newShortcut) {
            shortcut = newShortcut
            LocalConfigStore.saveHotKeyShortcut(newShortcut)
            registrationFailed = false
            return true
        }
        _ = apply(previous)
        registrationFailed = true
        return false
    }

    /// 注销全局快捷键（应用退出时调用）。
    func unregister() {
        hotKey?.unregister()
        isRegistered = false
    }

    private func apply(_ shortcut: HotKeyShortcut) -> Bool {
        guard let hotKey else { return false }
        let ok = hotKey.register(keyCode: shortcut.keyCode, modifiers: shortcut.carbonModifiers)
        isRegistered = ok
        return ok
    }
}
