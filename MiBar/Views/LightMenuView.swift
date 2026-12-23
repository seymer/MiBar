import AppKit
import SwiftUI

/// 菜单栏弹窗主视图：以台灯为核心，设备卡合并身份/状态/开关，场景在微调之前，温湿度降为次要信息；复杂设置统一进入独立设置窗口。
struct LightMenuView: View {
    @Bindable var manager: LampManager
    @Bindable var thermometerStore: ThermometerStore
    @State private var isShowingAbout = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if #available(macOS 26.0, *) {
                menuBase
                    .containerBackground(.clear, for: .window)
            } else {
                menuBase
            }
        }
        .task {
            await manager.start()
            thermometerStore.start()
        }
    }

    private var menuBase: some View {
        VStack(spacing: 0) {
            if let store = manager.selectedLamp, store.isConfigured {
                mainControlView(store: store)
            } else {
                onboardingView
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, 10)
        .frame(width: MenuBarWindowSizing.menuWidth)
        .fixedSize(horizontal: false, vertical: true)
        .overlay {
            if isShowingAbout {
                AboutModal(onDismiss: { isShowingAbout = false })
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
        }
        .animation(reduceMotion ? .none : .spring(response: 0.28, dampingFraction: 0.84), value: isShowingAbout)
        .animation(reduceMotion ? .none : .spring(response: 0.28, dampingFraction: 0.84), value: manager.selectedLampID)
        .background {
            GeometryReader { proxy in
                Color.clear
                    .overlay {
                        MenuBarWindowSizeSync(size: proxy.size)
                            .frame(width: 0, height: 0)
                    }
            }
        }
    }

    // MARK: - Onboarding

    private var onboardingView: some View {
        VStack(spacing: 12) {
            Image(systemName: "lightbulb")
                .font(.system(size: 26, weight: .regular))
                .foregroundStyle(.orange)
                .frame(width: 56, height: 56)
                .background(Circle().fill(Color.orange.opacity(0.12)))

            Text(onboardingTitle)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)

            Text(onboardingSubtitle)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Button(String(localized: "打开设置")) {
                    SettingsWindowController.shared.show(tab: .lamps)
                }
                .buttonStyle(MiBarPrimaryButtonStyle())

                Button(String(localized: "添加设备")) {
                    SettingsWindowController.shared.show(tab: .lamps, cloudImport: true)
                }
                .buttonStyle(MiBarSecondaryButtonStyle())
            }
            .padding(.top, 4)
        }
        .padding(.horizontal, 2)
        .padding(.vertical, 16)
    }

    /// 空状态文案区分「从未添加」「有记录但未配置」「当前台灯未配置」，避免保存过台灯信息时误报“尚未添加”。
    private var onboardingTitle: String {
        if manager.hasAnyConfiguredLamp {
            return String(localized: "当前台灯未配置")
        }
        if !manager.lamps.isEmpty {
            return String(localized: "台灯尚未配置")
        }
        return String(localized: "尚未添加台灯")
    }

    private var onboardingSubtitle: String {
        if manager.lamps.isEmpty {
            return String(localized: "在设置中添加米家台灯（米家扫码或手动填写 IP + Token），即可在菜单栏快速控制。")
        }
        return String(localized: "已保存的台灯缺少 IP 或 Token，请在「台灯与分组」中补全。")
    }

    // MARK: - Main Control

    private func mainControlView(store: LightStore) -> some View {
        VStack(spacing: 0) {
            if manager.lamps.count > 1 {
                lampSwitcherBar
                    .padding(.bottom, 8)
            }

            deviceCard(store: store)

            if !otherLampsOn.isEmpty {
                otherLampsHint
                    .padding(.top, 6)
            }

            if hasActiveStatus(store: store) {
                activeStatusLine(store: store)
                    .padding(.top, 6)
            }

            if !store.isConnected {
                offlineBanner(store: store)
                    .padding(.top, 8)
            }

            if !manager.groups.isEmpty {
                groupPowerRow
                    .padding(.top, 8)
            }

            if !store.profile.sceneOptions.isEmpty {
                sceneSection(store: store)
                    .padding(.top, 12)
            }

            slidersCard(store: store)
                .padding(.top, 12)

            if hasThermometerReading {
                thermometerCard
                    .padding(.top, 10)
            }

            panelDivider
                .padding(.top, 10)

            footerBar(store: store)
                .padding(.top, 6)
        }
    }

    private var panelDivider: some View {
        Rectangle()
            .fill(Color(nsColor: .separatorColor))
            .frame(height: 0.5)
    }

    private var cardDivider: some View {
        Rectangle()
            .fill(Color(nsColor: .separatorColor))
            .frame(height: 0.5)
    }

    // MARK: - Device Card (whole card toggles power; toggle on the right mirrors state)

    private func deviceCard(store: LightStore) -> some View {
        HStack(spacing: 10) {
            Button {
                guard store.isConfigured, !store.isWorking else { return }
                Task { await store.setPower(!store.state.isOn) }
            } label: {
                HStack(spacing: 10) {
                    ZStack {
                        Circle()
                            .fill(store.state.isOn ? Color.orange.opacity(0.16) : Color.primary.opacity(0.07))
                            .frame(width: 38, height: 38)
                        Image(systemName: store.state.isOn ? "lightbulb.fill" : "lightbulb")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(store.state.isOn ? Color.orange : Color.secondary)
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        Text(store.displayName)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        HStack(spacing: 4) {
                            Circle()
                                .fill(store.isConnected ? Color.green : Color.orange)
                                .frame(width: 5, height: 5)
                            Text(statusSummary(store: store))
                                .font(.system(size: 10.5, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 4)
                }
                .padding(.leading, 12)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(String(localized: "点击切换台灯开关"))
            .accessibilityLabel(store.displayName + " · " + statusSummary(store: store))
            .accessibilityHint(String(localized: "点击切换台灯开关"))

            LampPowerToggle(store: store)
                .padding(.trailing, 12)
                .padding(.vertical, 10)
        }
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
        }
    }

    // MARK: - Lamp Switcher Bar (all lamps with status dots)

    private var lampSwitcherBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(manager.lamps, id: \.lampID) { lamp in
                    lampSegment(lamp)
                }
            }
            .padding(.vertical, 1)
        }
    }

    private func lampSegment(_ lamp: LightStore) -> some View {
        let isSelected = lamp.lampID == manager.selectedLampID
        let dotColor: Color = {
            if !lamp.isConfigured { return Color.secondary.opacity(0.35) }
            if !lamp.isConnected { return Color.red.opacity(0.8) }
            return lamp.state.isOn ? Color.orange : Color.secondary.opacity(0.5)
        }()
        let stateText: String = {
            if !lamp.isConfigured { return String(localized: "未配置") }
            if !lamp.isConnected { return String(localized: "离线") }
            return lamp.state.isOn ? String(localized: "已开") : String(localized: "已关闭")
        }()
        let helpText = lamp.displayName + " · " + stateText

        return Button {
            manager.selectLamp(lamp.lampID)
        } label: {
            HStack(spacing: 5) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 6, height: 6)
                Text(lamp.displayName)
                    .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 9)
            .frame(height: 26)
            .background {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isSelected ? Color.orange.opacity(0.14) : Color.primary.opacity(0.045))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(
                        isSelected ? Color.orange.opacity(0.45) : Color.primary.opacity(0.07),
                        lineWidth: isSelected ? 1 : 0.8
                    )
            }
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(helpText)
        .accessibilityLabel(helpText)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    // MARK: - Other Lamps On Hint

    private var otherLampsOn: [LightStore] {
        manager.lamps.filter { lamp in
            lamp.lampID != manager.selectedLampID && lamp.isConfigured && lamp.state.isOn
        }
    }

    private var otherLampsHint: some View {
        let others = otherLampsOn
        let next = others.first
        let summary = otherLampsSummary(others)
        return Button {
            if let next { manager.selectLamp(next.lampID) }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "lightbulb.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.orange)
                Text(summary)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(String(localized: "切换"))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.orange)
                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(.orange.opacity(0.8))
            }
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.orange.opacity(0.22), lineWidth: 0.8)
            }
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(next.map { String(localized: "切换到 \($0.displayName)") } ?? summary)
        .accessibilityLabel(summary)
        .accessibilityHint(String(localized: "切换到下一盏开着的台灯"))
    }

    private func otherLampsSummary(_ others: [LightStore]) -> String {
        let countText = String(localized: "还有 \(others.count) 盏灯开着")
        let names = others.prefix(2).map(\.displayName).joined(separator: "、")
        if others.count <= 2 {
            return countText + " · " + names
        }
        return countText + " · " + names + "…"
    }

    private func statusSummary(store: LightStore) -> String {
        guard store.isConnected else { return String(localized: "离线") }
        guard store.state.isOn else { return String(localized: "已关闭") }
        return String(localized: "已开") + " · \(store.state.brightness)% · \(store.state.colorTemperature)K"
    }

    private func hasActiveStatus(store: LightStore) -> Bool {
        manager.groupCommandActivity != nil || store.state.delayEnabled
    }

    // MARK: - Active Status (only when something is happening)

    @ViewBuilder
    private func activeStatusLine(store: LightStore) -> some View {
        if let activity = manager.groupCommandActivity {
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini).scaleEffect(0.7)
                Text(String(localized: "分组执行中 · \(activity.groupName)"))
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Text("\(activity.completed)/\(activity.total)")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        } else if store.state.delayEnabled {
            HStack(spacing: 6) {
                Image(systemName: "timer")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.orange)
                Text(String(localized: "延时剩余 \(max(store.state.delayRemainMinutes, 0)) 分钟"))
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
            }
        }
    }

    // MARK: - Offline Banner (only when disconnected)

    private func offlineBanner(store: LightStore) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "wifi.slash")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.orange)
            Text(String(localized: "台灯离线，可能 IP 已变化"))
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 4)
            Button {
                Task { await store.discoverAndUpdateHost() }
            } label: {
                HStack(spacing: 4) {
                    if store.isDiscovering {
                        ProgressView().controlSize(.mini).scaleEffect(0.7)
                    }
                    Text(store.isDiscovering ? String(localized: "查找中…") : String(localized: "查找设备"))
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.orange)
                }
            }
            .buttonStyle(.plain)
            .disabled(store.isDiscovering || store.isWorking)
        }
    }

    // MARK: - Group Power Row (explicit power action, not tabs)

    private var groupPowerRow: some View {
        HStack(spacing: 6) {
            Text(String(localized: "分组"))
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.tertiary)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(manager.groups) { group in
                        let members = manager.lamps(in: group).filter(\.isConfigured)
                        let anyOn = members.contains(where: { $0.state.isOn })
                        let isRunning = manager.groupCommandActivity?.groupID == group.id
                        let helpText = anyOn
                            ? String(localized: "关闭 \(group.name) 内全部台灯")
                            : String(localized: "开启 \(group.name) 内全部台灯")
                        Button {
                            Task { await manager.applyGroupCommand(.power(!anyOn), to: group.id) }
                        } label: {
                            HStack(spacing: 4) {
                                if isRunning {
                                    ProgressView().controlSize(.mini).scaleEffect(0.6)
                                } else {
                                    Image(systemName: "power")
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundStyle(anyOn ? Color.orange : Color.secondary)
                                }
                                Text(group.name)
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 8)
                            .frame(height: 22)
                            .background {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(Color.primary.opacity(0.05))
                            }
                            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(members.isEmpty || isRunning)
                        .help(helpText)
                        .accessibilityLabel(helpText)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }

    // MARK: - Scene Section (hidden when the lamp has no modes)

    private func sceneSection(store: LightStore) -> some View {
        let modes = store.profile.sceneOptions
        return VStack(alignment: .leading, spacing: 8) {
            Text(String(localized: "场景"))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)

            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4),
                alignment: .leading,
                spacing: 8
            ) {
                ForEach(modes) { mode in
                    let isSelected = store.state.isOn && store.state.mode == mode.id
                    FlatModeTile(
                        title: mode.title,
                        icon: mode.icon,
                        isSelected: isSelected,
                        isEnabled: store.isConfigured
                    ) {
                        store.selectMode(mode.id)
                    }
                }
            }
        }
    }

    // MARK: - Sliders Card

    private func slidersCard(store: LightStore) -> some View {
        VStack(spacing: 12) {
            if !store.state.isOn {
                Text(String(localized: "台灯已关闭，开启后可调节"))
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            brightnessSection(store: store)
            cardDivider
            temperatureSection(store: store)
            cardDivider
            focusModeRow(store: store)
            if store.supportsDelayOff {
                cardDivider
                LightDelayOffRow(store: store)
            }
        }
        .padding(12)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
        }
    }

    private func brightnessSection(store: LightStore) -> some View {
        LightControlCapsuleSlider.brightness(
            value: Binding(
                get: { Double(store.state.brightness) },
                set: { store.state.brightness = min(max(Int($0.rounded()), 1), 100) }
            ),
            systemImage: brightnessIcon(store: store),
            isEnabled: store.state.isOn,
            onChanged: { store.scheduleBrightness(Int($0.rounded())) }
        )
        .help(String(localized: "调节亮度（↑ / ↓，每次 5%）"))
    }

    private func temperatureSection(store: LightStore) -> some View {
        let range = store.colorTemperatureRange
        let middle = range.lowerBound + (range.upperBound - range.lowerBound) / 2
        let presets = [range.lowerBound, middle, range.upperBound]
        let current = store.state.colorTemperature
        let nearest = presets.min { abs(current - $0) < abs(current - $1) } ?? middle

        return VStack(spacing: 6) {
            LightControlCapsuleSlider.colorTemperature(
                value: Binding(
                    get: { Double(store.state.colorTemperature) },
                    set: {
                        store.state.colorTemperature = min(max(Int($0.rounded()), range.lowerBound), range.upperBound)
                    }
                ),
                range: Double(range.lowerBound)...Double(range.upperBound),
                isEnabled: store.state.isOn,
                onChanged: { store.scheduleColorTemperature(Int($0.rounded())) }
            )
            .help(String(localized: "调节色温（← / →，每次 250K）"))

            HStack {
                colorTempPresetLabel(store: store, String(localized: "暖 \(range.lowerBound)K"), kelvin: range.lowerBound, isNearest: nearest == range.lowerBound)
                Spacer()
                colorTempPresetLabel(store: store, String(localized: "中性 \(middle)K"), kelvin: middle, isNearest: nearest == middle)
                Spacer()
                colorTempPresetLabel(store: store, String(localized: "冷 \(range.upperBound)K"), kelvin: range.upperBound, isNearest: nearest == range.upperBound)
            }
        }
    }

    private func colorTempPresetLabel(store: LightStore, _ title: String, kelvin: Int, isNearest: Bool) -> some View {
        Button {
            guard store.state.isOn else { return }
            store.scheduleColorTemperature(kelvin)
        } label: {
            Text(title)
                .font(.system(size: 10, weight: isNearest ? .semibold : .regular))
                .foregroundStyle(isNearest ? Color.primary : Color.secondary)
        }
        .buttonStyle(.plain)
        .disabled(!store.state.isOn)
        .opacity(store.state.isOn ? 1 : 0.55)
        .help(String(localized: "切换到 \(title)"))
    }

    // MARK: - Focus Mode Row (local focus/rest timer with light scenes)

    @ViewBuilder
    private func focusModeRow(store: LightStore) -> some View {
        let focus = manager.focusMode
        if focus.isActive {
            activeFocusRow(focus: focus, store: store)
        } else {
            idleFocusRow(store: store)
        }
    }

    private func idleFocusRow(store: LightStore) -> some View {
        let focus = manager.focusMode
        let plan = focus.selectedPlan
        let isEnabled = store.isConfigured && !store.isWorking
        return HStack(spacing: 8) {
            Image(systemName: "timer")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.orange)
                .frame(width: 16)

            VStack(alignment: .leading, spacing: 1) {
                Text(String(localized: "专注模式"))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.primary)
                Text(plan.summary)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Menu {
                ForEach(FocusModePolicy.plans) { option in
                    Button {
                        focus.selectPlan(option)
                    } label: {
                        if option.id == plan.id {
                            Label(option.durationTitle, systemImage: "checkmark")
                        } else {
                            Text(option.durationTitle)
                        }
                    }
                }
            } label: {
                HStack(spacing: 3) {
                    Text(plan.durationTitle)
                        .font(.system(size: 10.5, weight: .medium))
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 7.5, weight: .semibold))
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 7)
                .frame(height: 22)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .disabled(!isEnabled)
            .help(String(localized: "选择专注时长"))
            .accessibilityLabel(String(localized: "专注时长") + "：" + plan.durationTitle)

            Button {
                focus.start(lamp: store)
            } label: {
                Text(String(localized: "开始"))
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .frame(height: 22)
                    .background(Color.orange, in: Capsule(style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(!isEnabled)
            .opacity(isEnabled ? 1 : 0.5)
            .help(String(localized: "开始专注：切到专注灯光并倒计时"))
            .accessibilityLabel(String(localized: "开始专注模式"))
        }
    }

    private func activeFocusRow(focus: FocusModeStore, store: LightStore) -> some View {
        let isFocus = focus.phase == .focus
        let tint: Color = isFocus ? .orange : .teal
        let isTarget = focus.targetLampID == store.lampID
        let plan = focus.selectedPlan
        return VStack(spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: isFocus ? "timer" : "cup.and.saucer.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 16)

                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        Text(isFocus ? String(localized: "专注中") : String(localized: "休息中"))
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.primary)
                        if focus.isPaused {
                            Text(String(localized: "已暂停"))
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(.orange)
                        }
                    }
                    if isTarget {
                        Text(plan.summary)
                            .font(.system(size: 9.5))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    } else {
                        Button {
                            if let id = focus.targetLampID { manager.selectLamp(id) }
                        } label: {
                            Text(focus.displayTargetName + " · " + String(localized: "切换"))
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(.orange)
                                .lineLimit(1)
                        }
                        .buttonStyle(.plain)
                        .help(String(localized: "切换到 \(focus.displayTargetName)"))
                    }
                }

                Spacer(minLength: 4)

                Text(focus.formattedRemaining)
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(tint)

                focusIconButton(
                    icon: focus.isPaused ? "play.fill" : "pause.fill",
                    help: focus.isPaused ? String(localized: "继续专注") : String(localized: "暂停专注")
                ) {
                    focus.togglePause()
                }
                focusIconButton(icon: "stop.fill", help: String(localized: "停止专注模式")) {
                    focus.stop()
                }
            }

            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule(style: .continuous)
                        .fill(Color.primary.opacity(0.07))
                    Capsule(style: .continuous)
                        .fill(tint.opacity(0.8))
                        .frame(width: max(0, proxy.size.width * focus.progress))
                }
            }
            .frame(height: 3)
        }
    }

    private func focusIconButton(icon: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 22, height: 22)
                .background(Color.primary.opacity(0.06), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }

    // MARK: - Thermometer Card (temperature + humidity + battery + freshness)

    private var thermometerDevice: ThermometerDevice? {
        thermometerStore.devices.filter(\.isValid).first(where: { $0.isPrimary })
            ?? thermometerStore.devices.filter(\.isValid).first
    }

    private var hasThermometerReading: Bool {
        guard let device = thermometerDevice else { return false }
        return thermometerStore.reading(for: device) != nil
    }

    @ViewBuilder
    private var thermometerCard: some View {
        if let device = thermometerDevice, let reading = thermometerStore.reading(for: device) {
            Button {
                thermometerStore.beginEditing(device: device)
                SettingsWindowController.shared.show(tab: .thermometers, thermometerMAC: device.normalizedMAC)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "thermometer.medium")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)

                    Text(reading.temperatureString)
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.primary)

                    Text(String(localized: "湿度 \(reading.humidityString)"))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule(style: .continuous).fill(Color.primary.opacity(0.06)))

                    if let battery = reading.battery {
                        Text(String(localized: "电量 \(battery)%"))
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(battery <= 20 ? Color.orange : Color.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule(style: .continuous).fill(battery <= 20 ? Color.orange.opacity(0.12) : Color.primary.opacity(0.06)))
                    }

                    Spacer(minLength: 2)

                    Text(reading.relativeTimeString)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)

                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
                }
                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .help(device.name + " · " + String(localized: "点击查看历史趋势与详情"))
        }
    }

    // MARK: - Footer (four equal rounded buttons)

    private func footerBar(store: LightStore) -> some View {
        HStack(spacing: 8) {
            footerButton(title: String(localized: "设置"), icon: "gearshape") {
                SettingsWindowController.shared.show(tab: .general)
            }

            footerButton(title: String(localized: "刷新"), icon: "arrow.clockwise") {
                Task { await store.refresh() }
            }

            footerButton(title: String(localized: "关于"), icon: "info.circle") {
                isShowingAbout = true
            }

            footerButton(title: String(localized: "退出"), icon: "power") {
                NSApp.terminate(nil)
            }
        }
    }

    private func footerButton(title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .medium))
                Text(title)
                    .font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .frame(height: 32)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.8)
            }
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Helpers

    private func brightnessIcon(store: LightStore) -> String {
        switch store.state.brightness {
        case 0..<25: return "sun.min"
        case 25..<70: return "sun.max"
        default: return "sun.max.fill"
        }
    }
}

// MARK: - Power Toggle (local optimistic state, synced back to store)

private struct LampPowerToggle: View {
    @Bindable var store: LightStore
    @State private var isOn = false
    @State private var hasAppeared = false

    var body: some View {
        Toggle("", isOn: $isOn)
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
            .tint(.orange)
            .disabled(!store.isConfigured || store.isWorking)
            .accessibilityLabel(isOn ? String(localized: "关闭台灯") : String(localized: "开启台灯"))
            .onAppear {
                isOn = store.state.isOn
                hasAppeared = true
            }
            .onChange(of: store.state.isOn) { _, newValue in
                if !store.isWorking {
                    isOn = newValue
                }
            }
            .onChange(of: isOn) { _, newValue in
                guard hasAppeared, newValue != store.state.isOn else { return }
                Task {
                    await store.setPower(newValue)
                    isOn = store.state.isOn
                }
            }
    }
}

// MARK: - Flat Mode Tile (card with clear selected state)

private struct FlatModeTile: View {
    let title: String
    let icon: String
    let isSelected: Bool
    let isEnabled: Bool
    let action: () -> Void

    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(isSelected ? Color.orange : Color.secondary)
                    .frame(height: 18)
                Text(title)
                    .font(.system(size: 10.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .background {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isSelected ? Color.orange.opacity(0.12) : Color.primary.opacity(isHovered ? 0.07 : 0.04))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(
                        isSelected ? Color.orange.opacity(0.55) : Color.primary.opacity(0.08),
                        lineWidth: isSelected ? 1.2 : 0.8
                    )
            }
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .onHover { hovering in
            let update = { isHovered = isEnabled && hovering }
            if reduceMotion { update() } else { withAnimation(.easeOut(duration: 0.12), update) }
        }
        .accessibilityLabel(title)
        .accessibilityValue(isSelected ? String(localized: "已选中") : String(localized: "未选中"))
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .help(String(localized: "切换到 \(title)"))
    }
}
