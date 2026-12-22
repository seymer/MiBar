import AppKit
import Observation
import os.log
import SwiftUI

private nonisolated let settingsLogger = Logger(subsystem: "MiBar", category: "SettingsWindowController")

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
        case .appearance: return "macwindow"
        case .lamps: return "lightbulb"
        case .thermometers: return "thermometer"
        case .hotkey: return "keyboard"
        case .diagnostics: return "waveform.path.ecg"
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
    private var didPromoteActivationPolicy = false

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
            newWindow.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            newWindow.isOpaque = false
            newWindow.backgroundColor = .clear
            newWindow.titlebarAppearsTransparent = true
            newWindow.titleVisibility = .hidden
            newWindow.titlebarSeparatorStyle = .none
            newWindow.isMovableByWindowBackground = true
            newWindow.setContentSize(NSSize(width: 980, height: 720))
            newWindow.minSize = NSSize(width: 860, height: 600)
            newWindow.isReleasedWhenClosed = false
            newWindow.delegate = self
            newWindow.center()
            newWindow.setFrameAutosaveName("MiBarSettingsWindow")
            // fullSizeContentView 会让系统信号灯比标准窗口略偏左上；整体右移 6pt、下移 6pt。
            for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                guard let button = newWindow.standardWindowButton(type) else { continue }
                var frame = button.frame
                frame.origin.x += 6
                frame.origin.y -= 6
                button.frame = frame
            }
            window = newWindow
        }
        // MiBar 是 LSUIElement accessory app；临时提升为 regular 才能让设置窗口真正前置并获得焦点。
        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
            didPromoteActivationPolicy = true
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        // accessory → regular 的切换在部分场景（从菜单栏弹窗里点击设置）不会立即生效，
        // 导致窗口被压在其他 App 后面；立即 + 下一轮各前置一次，保证窗口真正来到最前面。
        window?.orderFrontRegardless()
        DispatchQueue.main.async { [weak self] in
            NSApp.activate(ignoringOtherApps: true)
            self?.window?.makeKeyAndOrderFront(nil)
        }
    }

    func windowWillClose(_ notification: Notification) {
        settingsLogger.info("关闭设置窗口")
        // 窗口保留复用，仅停止扫码轮询。
        manager?.cloudImport.cancelCloudQRLogin(silent: true)
        if didPromoteActivationPolicy {
            NSApp.setActivationPolicy(.accessory)
            didPromoteActivationPolicy = false
        }
    }
}
