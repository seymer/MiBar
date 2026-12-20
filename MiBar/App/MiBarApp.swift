import AppKit
import Carbon.HIToolbox
import SwiftUI
import os.log

private let appLogger = Logger(subsystem: "MiBar", category: "AppDelegate")

@main
struct MiBarApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Settings {
            EmptyView()
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let store = LightStore()
    private let thermometerStore = ThermometerStore()
    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private let hotKeyCenter = HotKeyCenter.shared
    private var keyEventMonitor: Any?

    /// 开灯时的双色灯泡：玻璃在深色菜单栏用亮黄、浅色用暖橙，底座随菜单栏明暗自适应为白/黑。
    private static let activeBulbImage: NSImage? = {
        let glass = NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(red: 1.0, green: 0.84, blue: 0.0, alpha: 1)
                : NSColor(red: 1.0, green: 0.58, blue: 0.0, alpha: 1)
        }
        let base = NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .white : .black
        }
        let configuration = NSImage.SymbolConfiguration(paletteColors: [glass, base])
        guard let symbol = NSImage(systemSymbolName: "lightbulb.fill", accessibilityDescription: "MiBar"),
              let image = symbol.withSymbolConfiguration(configuration) else { return nil }
        image.isTemplate = false
        return image
    }()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentSize = NSSize(width: 320, height: 420)
        popover.contentViewController = NSHostingController(
            rootView: LightMenuView(store: store, thermometerStore: thermometerStore)
        )
        self.popover = popover

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.target = self
            button.action = #selector(handleStatusItemClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        self.statusItem = item

        store.onCloudThermometersDiscovered = { [weak thermometerStore] records in
            thermometerStore?.updateCloudThermometers(records)
        }
        store.onThermometerDiscovered = { [weak thermometerStore] device, key in
            thermometerStore?.importFromCloud(device: device, bindKey: key)
        }
        thermometerStore.start()
        observeStatusItem()
        setupGlobalHotKey()
        installKeyboardMonitor()
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(handleSystemDidWake(_:)),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )
        Task { await store.start() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        if let keyEventMonitor {
            NSEvent.removeMonitor(keyEventMonitor)
            self.keyEventMonitor = nil
        }
        hotKeyCenter.unregister()
        store.stopBackgroundSync()
    }

    private func observeStatusItem() {
        withObservationTracking { [weak self] in
            guard let self else { return }
            _ = self.store.state.isOn
            _ = self.store.model
            _ = self.thermometerStore.configuration.showInMenuBar
            _ = self.thermometerStore.reading?.menuBarSummary
            _ = self.hotKeyCenter.shortcut
            _ = self.hotKeyCenter.isRegistered
            self.updateStatusButton()
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.observeStatusItem()
            }
        }
    }

    private func updateStatusButton() {
        guard let button = statusItem?.button else { return }
        let isOn = store.state.isOn
        if isOn, let activeBulb = Self.activeBulbImage {
            // 开灯：双色灯泡（暖色玻璃 + 自适应底座），颜色已烘焙在图片里，不再用 contentTintColor 着色。
            button.image = activeBulb
            button.contentTintColor = nil
        } else {
            // 关灯：空心灯泡保持 template，由系统按菜单栏明暗自适应为黑/白。
            // 注意必须保持 template，非 template 的 SF Symbol 会固定渲染成黑色且 contentTintColor 不生效。
            let image = NSImage(systemSymbolName: isOn ? "lightbulb.fill" : "lightbulb", accessibilityDescription: "MiBar")
            image?.isTemplate = true
            button.image = image
            button.contentTintColor = isOn ? .systemOrange : nil
        }

        let showsSummary = thermometerStore.configuration.showInMenuBar && thermometerStore.reading != nil
        if showsSummary, let reading = thermometerStore.reading {
            button.title = " \(reading.menuBarSummary)"
            button.imagePosition = .imageLeading
        } else {
            button.title = ""
            button.imagePosition = .imageOnly
        }

        let stateText = isOn ? "已开启" : "已关闭"
        button.setAccessibilityLabel(store.isConfigured ? "MiBar \(store.displayName) \(stateText)" : "MiBar")
        button.toolTip = store.isConfigured
            ? "MiBar · \(store.displayName) · \(stateText)\(hotKeyCenter.isRegistered ? "（\(hotKeyCenter.shortcut.displayString) 切换）" : "")"
            : "MiBar"
    }

    // MARK: - Shortcuts

    private func setupGlobalHotKey() {
        hotKeyCenter.configure { [weak self] in
            self?.handleTogglePowerShortcut()
        }
        updateStatusButton()
        if hotKeyCenter.isRegistered {
            appLogger.info("⌨️ [AppDelegate] 已注册全局快捷键 \(self.hotKeyCenter.shortcut.displayString, privacy: .public)")
        } else {
            appLogger.error("❌ [AppDelegate] 全局快捷键 \(self.hotKeyCenter.shortcut.displayString, privacy: .public) 注册失败（可能已被其他应用占用）")
        }
    }

    private func handleTogglePowerShortcut() {
        guard store.isConfigured else {
            showPopover()
            return
        }
        Task { await store.setPower(!store.state.isOn) }
    }

    /// 面板打开时捕获键盘事件，提供空格开关、方向键调节与数字键切换官方模式。
    private func installKeyboardMonitor() {
        keyEventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return self.handleKeyDown(event)
        }
    }

    private func handleKeyDown(_ event: NSEvent) -> NSEvent? {
        guard !hotKeyCenter.isRecording else { return event }
        guard let popover, popover.isShown, !store.isEditingConfiguration, store.isConfigured else {
            return event
        }
        // 方向键事件在 macOS 上会自带 .function / .numericPad 标志，不能把 .function 当作功能修饰键拦截；
        // 这里只拦截会改变快捷键语义的 command / control / option。
        let blockedModifiers: NSEvent.ModifierFlags = [.command, .control, .option]
        guard event.modifierFlags.intersection(blockedModifiers).isEmpty else { return event }
        if NSApp.keyWindow?.firstResponder is NSTextView { return event }

        switch Int(event.keyCode) {
        case kVK_Space:
            guard !event.isARepeat else { return nil }
            Task { await store.setPower(!store.state.isOn) }
            return nil
        case kVK_UpArrow:
            guard store.state.isOn else { return nil }
            store.scheduleBrightness(min(store.state.brightness + 5, 100))
            return nil
        case kVK_DownArrow:
            guard store.state.isOn else { return nil }
            store.scheduleBrightness(max(store.state.brightness - 5, 1))
            return nil
        case kVK_LeftArrow:
            guard store.state.isOn else { return nil }
            let tempRange = store.colorTemperatureRange
            store.scheduleColorTemperature(max(store.state.colorTemperature - 250, tempRange.lowerBound))
            return nil
        case kVK_RightArrow:
            guard store.state.isOn else { return nil }
            let tempRange = store.colorTemperatureRange
            store.scheduleColorTemperature(min(store.state.colorTemperature + 250, tempRange.upperBound))
            return nil
        default:
            let modes = store.profile.modes
            guard !modes.isEmpty,
                  let characters = event.charactersIgnoringModifiers,
                  let number = Int(characters),
                  (1...min(modes.count, 9)).contains(number) else {
                return event
            }
            guard !event.isARepeat else { return nil }
            store.selectMode(modes[number - 1].id)
            return nil
        }
    }

    // MARK: - Status Item

    @objc private func handleStatusItemClick(_ sender: Any?) {
        guard let event = NSApp.currentEvent else {
            togglePopover()
            return
        }
        if event.type == .rightMouseUp {
            showContextMenu()
        } else {
            togglePopover()
        }
    }

    private func togglePopover() {
        guard let popover else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            showPopover()
        }
    }

    private func showPopover() {
        guard let button = statusItem?.button, let popover, !popover.isShown else { return }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
        NSApp.activate(ignoringOtherApps: true)
        Task { await store.refreshIfNeeded() }
    }

    private var powerActionTitle: String {
        guard store.isConfigured else { return "配置台灯…" }
        return store.state.isOn ? "关闭台灯" : "开启台灯"
    }

    private func showContextMenu() {
        guard let statusItem else { return }
        let menu = NSMenu()
        let openItem = NSMenuItem(title: "打开 MiBar", action: #selector(openPanel), keyEquivalent: "")
        openItem.target = self
        menu.addItem(openItem)

        let toggleItem = NSMenuItem(title: powerActionTitle, action: #selector(togglePowerFromMenu), keyEquivalent: "l")
        toggleItem.target = self
        toggleItem.keyEquivalentModifierMask = [.control, .option]
        menu.addItem(toggleItem)

        menu.addItem(.separator())
        let quitItem = NSMenuItem(title: "退出 MiBar", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func togglePowerFromMenu() {
        handleTogglePowerShortcut()
    }

    @objc private func openPanel() {
        showPopover()
    }

    @objc private func handleSystemDidWake(_ notification: Notification) {
        Task { await store.refreshIfNeeded(minInterval: 2) }
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}
