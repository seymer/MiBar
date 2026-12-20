import AppIntents
import Foundation

/// 小组件中的台灯开关按钮：不直接访问设备，而是写入 App Group 待办命令交由主应用执行。
struct ToggleLampIntent: AppIntent {
    static let title: LocalizedStringResource = "切换台灯"
    static let description = IntentDescription("在小组件中切换台灯开关。")

    func perform() async throws -> some IntentResult {
        let store = WidgetSharedStore.shared
        guard let snapshot = store.loadSnapshot(), snapshot.lampConfigured else {
            return .result()
        }
        store.enqueueCommand(WidgetPendingCommand(action: .togglePower))
        return .result()
    }
}
