import AppKit
import Observation
import SwiftUI

/// 设置窗口侧边栏分页。
nonisolated enum SettingsTab: String, CaseIterable, Identifiable, Sendable {
    case general
    case appearance
    case lamps
    case thermometers
    case hotkey
    case diagnostics
    case about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return String(localized: "通用")
        case .appearance: return String(localized: "菜单栏与外观")
        case .lamps: return String(localized: "台灯与分组")
        case .thermometers: return String(localized: "温湿度计")
        case .hotkey: return String(localized: "快捷键")
        case .diagnostics: return String(localized: "诊断与统计")
        case .about: return String(localized: "关于")
        }
    }

    var icon: String {
        switch self {
        case .general: return "gearshape"
        case .appearance: return "menubar.rectangle"
        case .lamps: return "lightbulb.2"
        case .thermometers: return "thermometer.medium"
        case .hotkey: return "keyboard"
        case .diagnostics: return "stethoscope"
        case .about: return "info.circle"
        }
    }
}

/// 设置窗口导航状态（跨弹窗与设置窗口共享）。
@MainActor
@Observable
final class SettingsRouter {
    static let shared = SettingsRouter()

    var selectedTab: SettingsTab = .general
    var focusLampID: UUID?
    var focusThermometerMAC: String?
    var shouldOpenCloudImport = false

    func open(
        tab: SettingsTab,
        lampID: UUID? = nil,
        thermometerMAC: String? = nil,
        cloudImport: Bool = false
    ) {
        selectedTab = tab
        focusLampID = lampID
        focusThermometerMAC = thermometerMAC
        shouldOpenCloudImport = cloudImport
    }
}

/// 独立设置窗口控制器：管理窗口生命周期并承载 SwiftUI 设置根视图。
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    static let shared = SettingsWindowController()

    private var window: NSWindow?
    private weak var manager: LampManager?
    private weak var thermometerStore: ThermometerStore?

    private override init() {
        super.init()
    }

    func configure(manager: LampManager, thermometerStore: ThermometerStore) {
        self.manager = manager
        self.thermometerStore = thermometerStore
    }

    /// 打开（或前置）设置窗口并切换到指定分页。
    func show(
        tab: SettingsTab = .general,
        lampID: UUID? = nil,
        thermometerMAC: String? = nil,
        cloudImport: Bool = false
    ) {
        SettingsRouter.shared.open(
            tab: tab,
            lampID: lampID,
            thermometerMAC: thermometerMAC,
            cloudImport: cloudImport
        )
        guard let manager, let thermometerStore else { return }
        if window == nil {
            let content = SettingsRootView(manager: manager, thermometerStore: thermometerStore)
            let hosting = NSHostingController(rootView: content)
            let newWindow = NSWindow(contentViewController: hosting)
            newWindow.title = String(localized: "MiBar 设置")
            newWindow.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            newWindow.setContentSize(NSSize(width: 880, height: 600))
            newWindow.minSize = NSSize(width: 760, height: 520)
            newWindow.isReleasedWhenClosed = false
            newWindow.delegate = self
            newWindow.center()
            newWindow.setFrameAutosaveName("MiBarSettingsWindow")
            window = newWindow
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        // 窗口保留复用，仅停止扫码轮询。
        manager?.cloudImport.cancelCloudQRLogin(silent: true)
    }
}
