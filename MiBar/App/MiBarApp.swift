import AppKit
import Carbon.HIToolbox
import SwiftUI
import os.log

private nonisolated let appLogger = Logger(subsystem: "MiBar", category: "AppDelegate")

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
    private let manager = LampManager()
    private let thermometerStore = ThermometerStore()
    private let menuBarPreferences = MenuBarPreferencesStore.shared
    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private let hotKeyCenter = HotKeyCenter.shared
    private var keyEventMonitor: Any?
    /// 菜单栏左键开关请求进行中标记，避免快速连点重复下发。
    private var isTogglingFromStatusItem = false

    /// 开灯图标缓存（按样式 + 配色），避免每次状态刷新重复构建带调色板的符号图片。
    private var activeIconCache: [String: NSImage] = [:]

    private var currentStore: LightStore? {
        manager.selectedLamp
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        AppPreferencesStore.shared.applyAll()
        // 初始化通知代理：延时关灯提醒在结束前 1 分钟触发。
        _ = LightNotificationCenter.shared

        SettingsWindowController.shared.configure(manager: manager, thermometerStore: thermometerStore)

        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentSize = NSSize(width: 320, height: 420)
        let hosting = NSHostingController(
            rootView: LightMenuView(manager: manager, thermometerStore: thermometerStore)
        )
        // NSPopover 不会自动继承 NSApp.appearance，需显式给宿主视图与弹窗窗口设置，才能跟随「跟随系统 / 浅色 / 深色」偏好。
        hosting.view.appearance = NSApp.appearance
        popover.contentViewController = hosting
        self.popover = popover

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.target = self
            button.action = #selector(handleStatusItemClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        self.statusItem = item

        manager.cloudImport.onCloudThermometersDiscovered = { [weak thermometerStore] records in
            thermometerStore?.updateCloudThermometers(records)
        }
        manager.cloudImport.onThermometerDiscovered = { [weak thermometerStore] device, key in
            thermometerStore?.importFromCloud(device: device, bindKey: key)
        }
        thermometerStore.start()
        WidgetBridge.shared.start(lampManager: manager, thermometerStore: thermometerStore)
        observeStatusItem()
        setupGlobalHotKey()
        PreferencesSyncStore.shared.start()
        installKeyboardMonitor()
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(handleSystemDidWake(_:)),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )
        Task { await manager.start() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        if let keyEventMonitor {
            NSEvent.removeMonitor(keyEventMonitor)
            self.keyEventMonitor = nil
        }
        hotKeyCenter.unregister()
        PreferencesSyncStore.shared.stop()
        manager.stop()
        WidgetBridge.shared.stop()
        LightUsageStore.shared.flush()
    }

    private func observeStatusItem() {
        withObservationTracking { [weak self] in
            guard let self else { return }
            _ = AppPreferencesStore.shared.appearance
            _ = self.manager.selectedLampID
            _ = self.manager.lamps.count
            for lamp in self.manager.lamps {
                _ = lamp.state.isOn
                _ = lamp.isConnected
                _ = lamp.isConfigured
                _ = lamp.displayName
            }
            let focus = self.manager.focusMode
            _ = focus.isActive
            _ = focus.phase
            _ = focus.remainingSeconds
            _ = focus.isPaused
            _ = focus.targetLampID
            _ = focus.targetLampName
            if let store = self.manager.selectedLamp {
                _ = store.state.isOn
                _ = store.state.brightness
                _ = store.state.colorTemperature
                _ = store.state.delayEnabled
                _ = store.state.delayRemainMinutes
                _ = store.state.delayMinutes
                _ = store.model
                _ = store.displayName
                _ = store.isConfigured
            }
            _ = self.thermometerStore.configuration
            _ = self.thermometerStore.primaryDevice
            _ = self.thermometerStore.configuration.showInMenuBar
            _ = self.thermometerStore.reading
            _ = self.menuBarPreferences.preferences
            _ = self.hotKeyCenter.shortcut
            _ = self.hotKeyCenter.isRegistered
            self.updateStatusButton()
            WidgetBridge.shared.updateSnapshot()
        } onChange: { [weak self] in
            guard let self else { return }
            Task { @MainActor in
                self.applyPopoverAppearance()
                self.observeStatusItem()
            }
        }
    }

    /// 将「跟随系统 / 浅色 / 深色」外观同步到 NSPopover 的宿主视图与窗口。
    private func applyPopoverAppearance() {
        let appearance = NSApp.appearance
        popover?.contentViewController?.view.appearance = appearance
        popover?.contentViewController?.view.window?.appearance = appearance
    }

    private func updateStatusButton() {
        guard let button = statusItem?.button else { return }
        let preferences = menuBarPreferences.preferences
        let store = currentStore
        let isOn = store?.isConfigured == true && (store?.state.isOn ?? false)
        let otherOnCount = manager.lamps.filter { lamp in
            lamp.lampID != manager.selectedLampID && lamp.isConfigured && lamp.state.isOn
        }.count
        if isOn, let activeImage = activeIconImage(style: preferences.iconStyle, color: preferences.activeColor) {
            // 开灯：按样式与配色烘焙颜色（灯泡保留自适应底座），不再用 contentTintColor 着色。
            button.image = activeImage
            button.contentTintColor = nil
        } else {
            // 关灯：空心图标保持 template，由系统按菜单栏明暗自适应为黑/白。
            // 注意必须保持 template，非 template 的 SF Symbol 会固定渲染成黑色且 contentTintColor 不生效。
            let symbolName = isOn ? preferences.iconStyle.onSymbolName : preferences.iconStyle.offSymbolName
            let symbolConfiguration = NSImage.SymbolConfiguration(pointSize: preferences.iconStyle.symbolPointSize, weight: .regular)
            let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: "MiBar")?
                .withSymbolConfiguration(symbolConfiguration)
            image?.isTemplate = true
            button.image = image
            button.contentTintColor = isOn ? .systemOrange : nil
        }

        var titleParts: [String] = []
        let focus = manager.focusMode
        if focus.isActive {
            let minutes = focus.remainingMinutes
            if focus.phase == .focus {
                titleParts.append(String(localized: "专注 \(minutes)分"))
            } else {
                titleParts.append(String(localized: "休息 \(minutes)分"))
            }
        }
        if preferences.showDelayCountdown,
           let store, store.isConfigured, store.state.delayEnabled {
            let remain = store.state.delayRemainMinutes > 0 ? store.state.delayRemainMinutes : store.state.delayMinutes
            titleParts.append(String(localized: "\(remain)分"))
        }
        // 选中灯关闭但其他灯开着时，在图标旁提示数量（图标本身仍只反映选中灯）。
        if !isOn, otherOnCount > 0 {
            titleParts.append(String(localized: "另 \(otherOnCount) 盏亮"))
        }
        if thermometerStore.configuration.showInMenuBar, let reading = thermometerStore.reading {
            let summary = reading.menuBarSummary(format: preferences.thermometerFormat)
            if !summary.isEmpty {
                titleParts.append(summary)
            }
        }
        if titleParts.isEmpty {
            button.title = ""
            button.imagePosition = .imageOnly
        } else {
            button.title = " " + titleParts.joined(separator: " ")
            button.imagePosition = .imageLeading
        }

        let stateText = isOn ? String(localized: "已开启") : String(localized: "已关闭")
        let otherText = otherOnCount > 0 ? String(localized: "另有 \(otherOnCount) 盏台灯开着") : ""
        let clickHint = preferences.clickToTogglePower
            ? String(localized: "左键开关 · 右键或 ⌥左键打开面板")
            : String(localized: "左键或右键打开面板")
        let focusText: String = {
            guard focus.isActive else { return "" }
            let phaseText = focus.phase == .focus ? String(localized: "专注中") : String(localized: "休息中")
            let pausedText = focus.isPaused ? String(localized: "（已暂停）") : ""
            let minutesText = String(localized: "\(focus.remainingMinutes) 分钟")
            return phaseText + " " + minutesText + pausedText + " · " + focus.displayTargetName
        }()
        if let store, store.isConfigured {
            var extras: [String] = []
            if !otherText.isEmpty { extras.append(otherText) }
            if !focusText.isEmpty { extras.append(focusText) }
            let suffix = extras.isEmpty ? "" : " · " + extras.joined(separator: " · ")
            button.setAccessibilityLabel(String(localized: "MiBar \(store.displayName) \(stateText)") + suffix)
            let hotKeyHint = hotKeyCenter.isRegistered
                ? String(localized: "（\(hotKeyCenter.shortcut.displayString) 切换）")
                : ""
            button.toolTip = String(localized: "MiBar · \(store.displayName) · \(stateText)\(hotKeyHint)") + suffix + " · " + clickHint
        } else {
            button.setAccessibilityLabel("MiBar")
            button.toolTip = "MiBar · " + clickHint
        }
        // 状态栏宽度变化后重新定位已打开的弹窗，避免弹窗与图标错位。
        DispatchQueue.main.async { [weak self] in
            self?.repositionPopoverIfNeeded()
        }
    }

    /// 菜单栏图标宽度变化时同步更新弹窗定位矩形。
    private func repositionPopoverIfNeeded() {
        guard let popover, popover.isShown, let button = statusItem?.button else { return }
        popover.positioningRect = button.bounds
    }

    /// 构建开灯状态的菜单栏图标：使用所选 SF Symbol 的 fill 变体并按开灯配色着色；
    /// 灯泡 / LED / 台灯的底座等次层随菜单栏明暗自适应为黑或白，圆环灯泡外圈则以同色半透明光晕呈现。
    private func activeIconImage(style: MenuBarIconStyle, color: MenuBarActiveColor) -> NSImage? {
        let cacheKey = "\(style.rawValue)-\(color.rawValue)"
        if let cached = activeIconCache[cacheKey] {
            return cached
        }
        let base = NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .white : .black
        }
        // 灯泡 / LED / 台灯用两层调色板：主层用开灯配色，底座等次层随菜单栏明暗自适应
        // （单层符号如 lamp.desk.fill 只取第一层颜色）。
        let activeColor = Self.activeColorNSColor(color)
        let sizeConfiguration = NSImage.SymbolConfiguration(pointSize: style.symbolPointSize, weight: .regular)
        let configuration: NSImage.SymbolConfiguration
        if style == .circleBulb {
            // 圆环灯泡：内灯泡实色、外圈同色约 45% 透明度的光晕——避免实心黑/白圆盘刺眼或黄灯泡对比不足，
            // 同时让外圈轮廓清晰，不会因过淡而显得比实际尺寸小。
            let halo = activeColor.withAlphaComponent(0.45)
            configuration = sizeConfiguration.applying(NSImage.SymbolConfiguration(paletteColors: [activeColor, halo]))
        } else {
            configuration = sizeConfiguration.applying(NSImage.SymbolConfiguration(paletteColors: [activeColor, base]))
        }
        guard let symbol = NSImage(systemSymbolName: style.onSymbolName, accessibilityDescription: "MiBar"),
              let image = symbol.withSymbolConfiguration(configuration) else {
            return nil
        }
        image.isTemplate = false
        activeIconCache[cacheKey] = image
        return image
    }

    /// 开灯配色映射：暖黄随菜单栏明暗自适应（深色亮黄 / 浅色暖橙），其余为固定色。
    private static func activeColorNSColor(_ color: MenuBarActiveColor) -> NSColor {
        switch color {
        case .warm:
            return NSColor(name: nil) { appearance in
                appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                    ? NSColor(red: 1.0, green: 0.84, blue: 0.0, alpha: 1)
                    : NSColor(red: 1.0, green: 0.58, blue: 0.0, alpha: 1)
            }
        case .amber:
            return NSColor(red: 1.0, green: 0.62, blue: 0.10, alpha: 1)
        case .blue:
            return NSColor(red: 0.30, green: 0.68, blue: 1.0, alpha: 1)
        case .green:
            return NSColor(red: 0.30, green: 0.82, blue: 0.62, alpha: 1)
        }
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
        guard let store = currentStore, store.isConfigured else {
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
        guard let popover, popover.isShown,
              let store = currentStore, store.isConfigured else {
            return event
        }
        // 方向键事件在 macOS 上会自带 .function / .numericPad 标志，不能把 .function 当作功能修饰键拦截；
        // 这里只拦截会改变快捷键语义的 command / control / option。
        let blockedModifiers: NSEvent.ModifierFlags = [.command, .control, .option]
        guard event.modifierFlags.intersection(blockedModifiers).isEmpty else { return event }
        if NSApp.keyWindow?.firstResponder is NSTextView { return event }
        // 面板滑块获得焦点时，方向键由滑块自身以可访问步进处理，避免全局监听抢占。
        if LightSliderKeyboardFocus.shared.hasFocusedSlider,
           [kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow].contains(Int(event.keyCode)) {
            return event
        }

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
            let scenes = store.profile.sceneOptions
            guard !scenes.isEmpty,
                  let characters = event.charactersIgnoringModifiers,
                  let number = Int(characters),
                  (1...min(scenes.count, 9)).contains(number) else {
                return event
            }
            guard !event.isARepeat else { return nil }
            store.selectMode(scenes[number - 1].id)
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
            // 右键直接打开主面板，便于调光、切换场景与多灯/分组操作。
            togglePopover()
            return
        }
        let preferences = menuBarPreferences.preferences
        guard preferences.clickToTogglePower else {
            togglePopover()
            return
        }
        if event.modifierFlags.contains(.option) {
            // ⌥ + 左键保留直接打开面板的入口。
            togglePopover()
        } else {
            togglePowerFromStatusItem()
        }
    }

    /// 菜单栏左键直接开关当前选中的台灯；未配置或离线时改为打开面板提示。
    private func togglePowerFromStatusItem() {
        guard let store = currentStore, store.isConfigured, store.isConnected else {
            showPopover()
            return
        }
        guard !store.isWorking, !isTogglingFromStatusItem else { return }
        isTogglingFromStatusItem = true
        let target = !store.state.isOn
        Task { @MainActor in
            await store.setPower(target)
            self.isTogglingFromStatusItem = false
            if store.state.isOn != target {
                // 写入失败（例如刚离线）：打开面板显示离线提示与错误状态。
                self.showPopover()
            }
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
        // 外观偏好可能在关闭弹窗期间改变，每次打开时同步一次；弹窗窗口创建后再同步一次窗口外观。
        applyPopoverAppearance()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        applyPopoverAppearance()
        popover.contentViewController?.view.window?.makeKey()
        NSApp.activate(ignoringOtherApps: true)
        Task { await manager.selectedLamp?.refreshIfNeeded(silent: true) }
    }

    private var powerActionTitle: String {
        guard let store = currentStore, store.isConfigured else { return String(localized: "配置台灯…") }
        return store.state.isOn ? String(localized: "关闭台灯") : String(localized: "开启台灯")
    }

    private func showContextMenu() {
        guard let statusItem else { return }
        let menu = NSMenu()
        menu.autoenablesItems = false

        let openItem = NSMenuItem(title: String(localized: "打开 MiBar"), action: #selector(openPanel), keyEquivalent: "")
        openItem.target = self
        openItem.isEnabled = true
        menu.addItem(openItem)

        let settingsItem = NSMenuItem(title: String(localized: "设置…"), action: #selector(openSettingsFromMenu), keyEquivalent: ",")
        settingsItem.target = self
        settingsItem.keyEquivalentModifierMask = [.command]
        settingsItem.isEnabled = true
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let toggleItem = NSMenuItem(title: powerActionTitle, action: #selector(togglePowerFromMenu), keyEquivalent: "l")
        toggleItem.target = self
        toggleItem.keyEquivalentModifierMask = [.control, .option]
        toggleItem.isEnabled = true
        menu.addItem(toggleItem)

        appendLampItems(to: menu)
        appendGroupItems(to: menu)

        if let store = currentStore, store.isConfigured {
            let canControl = store.isConnected && !store.isWorking
            appendModeItems(to: menu, canControl: canControl)
            appendBrightnessItems(to: menu, canControl: canControl)
            appendDelayItems(to: menu, canControl: canControl)

            menu.addItem(.separator())
            let refreshItem = NSMenuItem(title: String(localized: "刷新状态"), action: #selector(refreshFromMenu), keyEquivalent: "r")
            refreshItem.target = self
            refreshItem.keyEquivalentModifierMask = [.command]
            refreshItem.isEnabled = !store.isWorking
            menu.addItem(refreshItem)
        }

        menu.addItem(.separator())
        let quitItem = NSMenuItem(title: String(localized: "退出 MiBar"), action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        quitItem.isEnabled = true
        menu.addItem(quitItem)

        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    /// 台灯子菜单：列出全部台灯并切换当前台灯。
    private func appendLampItems(to menu: NSMenu) {
        guard !manager.lamps.isEmpty else { return }
        let lampItem = NSMenuItem(title: String(localized: "当前台灯"), action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        submenu.autoenablesItems = false
        for (index, store) in manager.lamps.enumerated() {
            let title = store.isConfigured
                ? "\(store.displayName)\(store.state.isOn ? String(localized: " · 开") : String(localized: " · 关"))"
                : "\(store.displayName)\(String(localized: " · 未配置"))"
            let item = NSMenuItem(title: title, action: #selector(selectLampFromMenu(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
            item.state = store.lampID == manager.selectedLampID ? .on : .off
            item.isEnabled = true
            submenu.addItem(item)
        }
        lampItem.submenu = submenu
        lampItem.isEnabled = true
        menu.addItem(lampItem)
    }

    /// 分组子菜单：对分组内台灯批量开启/关闭。
    private func appendGroupItems(to menu: NSMenu) {
        guard !manager.groups.isEmpty else { return }
        let groupItem = NSMenuItem(title: String(localized: "分组控制"), action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        submenu.autoenablesItems = false
        for (index, group) in manager.groups.enumerated() {
            let onItem = NSMenuItem(title: String(localized: "开启 \(group.name)"), action: #selector(groupPowerOnFromMenu(_:)), keyEquivalent: "")
            onItem.target = self
            onItem.tag = index
            onItem.isEnabled = true
            submenu.addItem(onItem)

            let offItem = NSMenuItem(title: String(localized: "关闭 \(group.name)"), action: #selector(groupPowerOffFromMenu(_:)), keyEquivalent: "")
            offItem.target = self
            offItem.tag = index
            offItem.isEnabled = true
            submenu.addItem(offItem)

            if index < manager.groups.count - 1 {
                submenu.addItem(.separator())
            }
        }
        groupItem.submenu = submenu
        groupItem.isEnabled = true
        menu.addItem(groupItem)
    }

    /// 场景子菜单：官方模式或内置预设场景，当前场景打勾；未连接或忙碌时禁用。
    private func appendModeItems(to menu: NSMenu, canControl: Bool) {
        guard let store = currentStore else { return }
        let profile = store.profile
        let scenes = profile.sceneOptions
        guard !scenes.isEmpty else { return }
        let menuTitle = profile.supportsModes ? String(localized: "灯光模式") : String(localized: "场景")
        let modeItem = NSMenuItem(title: menuTitle, action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        submenu.autoenablesItems = false
        for option in scenes {
            let item = NSMenuItem(title: option.title, action: #selector(selectModeFromMenu(_:)), keyEquivalent: "")
            item.target = self
            item.tag = option.id
            item.state = store.state.mode == option.id ? .on : .off
            item.isEnabled = canControl
            submenu.addItem(item)
        }
        modeItem.submenu = submenu
        modeItem.isEnabled = canControl
        menu.addItem(modeItem)
    }

    /// 亮度快捷档子菜单：25/50/75/100%，与当前亮度一致时打勾。
    private func appendBrightnessItems(to menu: NSMenu, canControl: Bool) {
        guard let store = currentStore else { return }
        let brightnessItem = NSMenuItem(title: String(localized: "亮度"), action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        submenu.autoenablesItems = false
        for preset in [25, 50, 75, 100] {
            let item = NSMenuItem(title: String(localized: "\(preset)%"), action: #selector(setBrightnessFromMenu(_:)), keyEquivalent: "")
            item.target = self
            item.tag = preset
            item.state = store.state.brightness == preset ? .on : .off
            item.isEnabled = canControl && store.state.isOn
            submenu.addItem(item)
        }
        brightnessItem.submenu = submenu
        brightnessItem.isEnabled = canControl && store.state.isOn
        menu.addItem(brightnessItem)
    }

    /// 延时关灯子菜单：15/30/60 分钟与取消，当前设定时长打勾。
    private func appendDelayItems(to menu: NSMenu, canControl: Bool) {
        guard let store = currentStore, store.supportsDelayOff else { return }
        let delayItem = NSMenuItem(title: String(localized: "延时关灯"), action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        submenu.autoenablesItems = false
        for minutes in [15, 30, 60] {
            let item = NSMenuItem(title: String(localized: "\(minutes) 分钟后关灯"), action: #selector(setDelayFromMenu(_:)), keyEquivalent: "")
            item.target = self
            item.tag = minutes
            item.state = (store.state.delayEnabled && store.state.delayMinutes == minutes) ? .on : .off
            item.isEnabled = canControl && store.state.isOn
            submenu.addItem(item)
        }
        if store.state.delayEnabled {
            submenu.addItem(.separator())
            let remain = store.state.delayRemainMinutes > 0 ? store.state.delayRemainMinutes : store.state.delayMinutes
            let remainItem = NSMenuItem(title: String(localized: "剩余 \(remain) 分钟"), action: nil, keyEquivalent: "")
            remainItem.isEnabled = false
            submenu.addItem(remainItem)

            let cancelItem = NSMenuItem(title: String(localized: "取消延时关灯"), action: #selector(cancelDelayFromMenu), keyEquivalent: "")
            cancelItem.target = self
            cancelItem.isEnabled = canControl
            submenu.addItem(cancelItem)
        }
        delayItem.submenu = submenu
        delayItem.isEnabled = canControl && (store.state.isOn || store.state.delayEnabled)
        menu.addItem(delayItem)
    }

    @objc private func togglePowerFromMenu() {
        handleTogglePowerShortcut()
    }

    @objc private func selectLampFromMenu(_ sender: NSMenuItem) {
        guard manager.lamps.indices.contains(sender.tag) else { return }
        manager.selectLamp(manager.lamps[sender.tag].lampID)
    }

    @objc private func groupPowerOnFromMenu(_ sender: NSMenuItem) {
        guard manager.groups.indices.contains(sender.tag) else { return }
        let groupID = manager.groups[sender.tag].id
        Task { await manager.applyGroupCommand(.power(true), to: groupID) }
    }

    @objc private func groupPowerOffFromMenu(_ sender: NSMenuItem) {
        guard manager.groups.indices.contains(sender.tag) else { return }
        let groupID = manager.groups[sender.tag].id
        Task { await manager.applyGroupCommand(.power(false), to: groupID) }
    }

    @objc private func selectModeFromMenu(_ sender: NSMenuItem) {
        currentStore?.selectMode(sender.tag)
    }

    @objc private func setBrightnessFromMenu(_ sender: NSMenuItem) {
        currentStore?.scheduleBrightness(sender.tag)
    }

    @objc private func setDelayFromMenu(_ sender: NSMenuItem) {
        guard let store = currentStore else { return }
        Task { await store.setDelayOff(minutes: sender.tag) }
    }

    @objc private func cancelDelayFromMenu() {
        guard let store = currentStore else { return }
        Task { await store.cancelDelayOff() }
    }

    @objc private func refreshFromMenu() {
        guard let store = currentStore else { return }
        Task { await store.refresh() }
    }

    @objc private func openPanel() {
        showPopover()
    }

    @objc private func openSettingsFromMenu() {
        SettingsWindowController.shared.show(tab: .general)
    }

    @objc private func handleSystemDidWake(_ notification: Notification) {
        manager.focusMode.tick()
        Task { await manager.refreshAllIfNeeded(minInterval: 2) }
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}
