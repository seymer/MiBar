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
    private var globalHotKey: GlobalHotKey?
    private var isGlobalHotKeyRegistered = false
    private var keyEventMonitor: Any?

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
        globalHotKey?.unregister()
        globalHotKey = nil
    }

    private func observeStatusItem() {
        withObservationTracking { [weak self] in
            guard let self else { return }
            _ = self.store.state.isOn
            _ = self.store.model
            _ = self.thermometerStore.configuration.showInMenuBar
            _ = self.thermometerStore.reading?.menuBarSummary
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
        let image = NSImage(systemSymbolName: isOn ? "lightbulb.fill" : "lightbulb", accessibilityDescription: "MiBar")
        image?.isTemplate = !isOn
        button.image = image
        button.contentTintColor = isOn ? .systemYellow : nil

        if thermometerStore.configuration.showInMenuBar, let reading = thermometerStore.reading {
            button.title = " \(reading.menuBarSummary)"
            button.imagePosition = .imageLeading
        } else {
            button.title = ""
            button.imagePosition = .imageOnly
        }

        let stateText = isOn ? "已开启" : "已关闭"
        button.setAccessibilityLabel(store.isConfigured ? "MiBar \(store.displayName) \(stateText)" : "MiBar")
        button.toolTip = store.isConfigured
            ? "MiBar · \(store.displayName) · \(stateText)\(isGlobalHotKeyRegistered ? "（⌃⌥L 切换）" : "")"
            : "MiBar"
    }

    // MARK: - Shortcuts

    private func setupGlobalHotKey() {
        let hotKey = GlobalHotKey { [weak self] in
            self?.handleTogglePowerShortcut()
        }
        if hotKey.register(keyCode: UInt32(kVK_ANSI_L), modifiers: UInt32(controlKey | optionKey)) {
            globalHotKey = hotKey
            isGlobalHotKeyRegistered = true
            updateStatusButton()
            appLogger.info("⌨️ [AppDelegate] 已注册全局快捷键 ⌃⌥L")
        } else {
            isGlobalHotKeyRegistered = false
            appLogger.error("❌ [AppDelegate] 全局快捷键 ⌃⌥L 注册失败（可能已被其他应用占用）")
        }
    }

    private func handleTogglePowerShortcut() {
        guard store.isConfigured else {
            showPopover()
            return
        }
        Task { await store.setPower(!store.state.isOn) }
    }

    /// 面板打开时捕获键盘事件，提供空格开关、方向键调节与数字键预设。
    private func installKeyboardMonitor() {
        keyEventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return self.handleKeyDown(event)
        }
    }

    private func handleKeyDown(_ event: NSEvent) -> NSEvent? {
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
            store.scheduleColorTemperature(max(store.state.colorTemperature - 250, 2_700))
            return nil
        case kVK_RightArrow:
            guard store.state.isOn else { return nil }
            store.scheduleColorTemperature(min(store.state.colorTemperature + 250, 6_500))
            return nil
        default:
            guard let characters = event.charactersIgnoringModifiers,
                  let number = Int(characters),
                  (1...LightPresetItem.allPresets.count).contains(number) else {
                return event
            }
            guard !event.isARepeat else { return nil }
            let preset = LightPresetItem.allPresets[number - 1]
            store.applyPreset(colorTemperature: preset.colorTemperature, brightness: preset.brightness)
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
