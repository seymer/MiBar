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
        .commands {
            // 替换 SwiftUI 默认的空白 Settings 场景菜单项，让应用菜单的「设置… ⌘,」打开自定义设置窗口。
            CommandGroup(replacing: .appSettings) {
                Button(String(localized: "设置…")) {
                    SettingsWindowController.shared.show(tab: .general)
                }
                .keyboardShortcut(",", modifiers: .command)
            }
            CommandGroup(after: .appSettings) {
                Button(String(localized: "刷新当前台灯")) {
                    appDelegate.refreshSelectedLamp()
                }
                .keyboardShortcut("r", modifiers: .command)
            }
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

    /// Dock 应用图标渲染尺寸：覆盖 Dock 最大图标尺寸的 2x 视网膜像素。
    private let appIconPixelSize: CGFloat = 256
    private var currentAppIconStyle: MenuBarIconStyle?
    private var currentAppIconLit: CGFloat = 0
    private var targetAppIconLit: CGFloat = 0
    private var appIconAnimationTask: Task<Void, Never>?

    private var currentStore: LightStore? {
        manager.selectedLamp
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        guard ensureSingleInstance() else { return }
        AppPreferencesStore.shared.applyAll()
        setupAppIcon()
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

    /// 同一 bundle id 只允许一个实例运行，避免多个 MiBar 共享偏好/钥匙串/全局快捷键导致状态互相覆盖。
    private func ensureSingleInstance() -> Bool {
        guard let bundleID = Bundle.main.bundleIdentifier else { return true }
        let currentPID = ProcessInfo.processInfo.processIdentifier
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .filter { $0.processIdentifier != currentPID && !$0.isTerminated }
        guard let existing = others.first else { return true }

        existing.activate(options: [.activateAllWindows])
        appLogger.warning("⚠️ [AppDelegate] 检测到已运行的 MiBar 实例 PID=\(existing.processIdentifier)，当前实例退出")
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = String(localized: "MiBar 已在运行")
        alert.informativeText = String(localized: "请使用菜单栏中的现有实例；如果它是旧版本，请先退出后再打开新版本。")
        alert.addButton(withTitle: String(localized: "好"))
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
        NSApp.terminate(nil)
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        appIconAnimationTask?.cancel()
        appIconAnimationTask = nil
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
            _ = focus.remainingMinutes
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
                self.refreshAppIcon(animated: true)
                self.observeStatusItem()
            }
        }
    }

    /// 当前选中的台灯是否处于开灯状态（未配置视为熄灭）。
    private var isCurrentLampOn: Bool {
        guard let store = currentStore else { return false }
        return store.isConfigured && store.state.isOn
    }

    /// 初始化 Dock 应用图标（使用当前选中的菜单栏图标样式，亮灭跟随当前台灯开关状态）。
    private func setupAppIcon() {
        let style = menuBarPreferences.preferences.iconStyle
        let lit: CGFloat = isCurrentLampOn ? 1 : 0
        currentAppIconStyle = style
        currentAppIconLit = lit
        targetAppIconLit = lit
        NSApp.applicationIconImage = AppIconRenderer.image(style: style, litFraction: lit, pixelSize: appIconPixelSize)
    }

    /// 同步 Dock 图标：样式切换立即生效；开关灯时平滑过渡灯的亮灭（开灯橙色亮起，关灯白色熄灭）。
    private func refreshAppIcon(animated: Bool) {
        let style = menuBarPreferences.preferences.iconStyle
        let target: CGFloat = isCurrentLampOn ? 1 : 0

        if currentAppIconStyle != style {
            appIconAnimationTask?.cancel()
            appIconAnimationTask = nil
            currentAppIconStyle = style
            currentAppIconLit = target
            targetAppIconLit = target
            NSApp.applicationIconImage = AppIconRenderer.image(style: style, litFraction: target, pixelSize: appIconPixelSize)
            return
        }
        // 已经在向同一目标过渡（或已处于目标状态）时不重复启动。
        if abs(targetAppIconLit - target) < 0.001 {
            if appIconAnimationTask != nil { return }
            if abs(currentAppIconLit - target) < 0.001 { return }
        }
        appIconAnimationTask?.cancel()
        targetAppIconLit = target
        let start = currentAppIconLit
        let duration: Double = 0.65
        guard animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            currentAppIconLit = target
            appIconAnimationTask = nil
            NSApp.applicationIconImage = AppIconRenderer.image(style: style, litFraction: target, pixelSize: appIconPixelSize)
            return
        }
        let frameInterval: Double = 1.0 / 30.0
        let frameCount = max(Int((duration / frameInterval).rounded()), 1)
        appIconAnimationTask = Task { @MainActor [weak self] in
            for step in 1...frameCount {
                try? await Task.sleep(nanoseconds: UInt64(frameInterval * 1_000_000_000))
                if Task.isCancelled { return }
                guard let self else { return }
                let progress = CGFloat(step) / CGFloat(frameCount)
                let eased = 0.5 - 0.5 * cos(progress * .pi)
                let lit = start + (target - start) * eased
                self.currentAppIconLit = lit
                NSApp.applicationIconImage = AppIconRenderer.image(
                    style: style,
                    litFraction: lit,
                    pixelSize: self.appIconPixelSize
                )
            }
            guard let self else { return }
            self.currentAppIconLit = target
            self.appIconAnimationTask = nil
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
        case .coral:
            return NSColor(red: 1.0, green: 0.45, blue: 0.40, alpha: 1)
        case .purple:
            return NSColor(red: 0.72, green: 0.50, blue: 1.0, alpha: 1)
        case .pink:
            return NSColor(red: 1.0, green: 0.50, blue: 0.74, alpha: 1)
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

    /// 应用菜单 ⌘R：手动刷新当前选中台灯状态。
    func refreshSelectedLamp() {
        guard let store = currentStore, store.isConfigured else { return }
        Task { await store.refresh() }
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

    @objc private func handleSystemDidWake(_ notification: Notification) {
        manager.focusMode.tick()
        refreshAppIcon(animated: false)
        Task { await manager.refreshAllIfNeeded(minInterval: 2) }
    }
}
