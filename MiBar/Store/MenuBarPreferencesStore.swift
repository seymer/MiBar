import Foundation
import Observation

/// 菜单栏显示偏好存储：本地持久化，所有修改通过 `update` 写回偏好设置。
@MainActor
@Observable
final class MenuBarPreferencesStore {
    static let shared = MenuBarPreferencesStore()

    var preferences: MenuBarPreferences

    init() {
        preferences = LocalConfigStore.readMenuBarPreferences()
    }

    /// 修改偏好并持久化；值未变化时不触发写入与界面刷新。
    func update(_ mutate: (inout MenuBarPreferences) -> Void) {
        var updated = preferences
        mutate(&updated)
        guard updated != preferences else { return }
        preferences = updated
        LocalConfigStore.saveMenuBarPreferences(updated)
        PreferencesSyncStore.shared.pushMenuBarPreferences(updated)
    }

    /// 应用来自 iCloud 的远端偏好：只更新本地状态与持久化，不回写云端。
    func applySynced(_ syncedPreferences: MenuBarPreferences) {
        guard syncedPreferences != preferences else { return }
        preferences = syncedPreferences
        LocalConfigStore.saveMenuBarPreferences(syncedPreferences)
    }
}
