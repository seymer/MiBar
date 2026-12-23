import AppKit
import SwiftUI

/// 型号专属设置页：按当前台灯 profile 动态展示 lamp38 / lamp22 的扩展能力。
/// 所有能力均来自 `LightProfile` 可选字段，读取失败的区块只显示提示，不影响主面板控制。
struct LightCapabilitiesView: View {
    @Bindable var store: LightStore
    let onBack: () -> Void

    @State private var isBackHovered = false
    @State private var isCustomModesExpanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var profile: LightProfile {
        store.profile
    }

    /// 台灯离线或正在执行命令时禁用写入控件。
    private var isBusy: Bool {
        store.isWorking || !store.isConnected
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerBar

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 12) {
                    if !store.isConnected {
                        offlineHint
                    }

                    if let gradient = profile.gradientTime {
                        gradientSection(gradient)
                    }
                    if let powerOn = profile.powerOnState {
                        powerOnSection(powerOn)
                    }
                    if let focus = profile.focusMode {
                        focusSection(focus)
                    }
                    if let toggle = profile.actions.first(where: { $0.id == "toggle" }) {
                        actionSection(toggle)
                    }
                    if let vendor = profile.vendor {
                        vendorSections(vendor)
                    }
                }
            }
            .frame(maxHeight: .infinity)
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 8) {
            Button {
                withAnimation(reduceMotion ? nil : .default) { onBack() }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left")
                        .scaledFont(size: 12, weight: .semibold)
                    Text(String(localized: "列表"))
                        .scaledFont(size: 13, weight: .medium)
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, 8)
                .frame(height: 32)
                .background {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(isBackHovered ? Color.primary.opacity(0.08) : Color.clear)
                }
            }
            .buttonStyle(.plain)
            .onHover { isBackHovered = $0 }

            Spacer(minLength: 4)

            Text(String(localized: "\(store.displayName) · 专属设置"))
                .scaledFont(size: 14.5, weight: .semibold)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)

            Spacer(minLength: 4)

            Button {
                Task { await store.refresh() }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .scaledFont(size: 12, weight: .semibold)
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .background {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.primary.opacity(0.05))
                    }
            }
            .buttonStyle(.plain)
            .disabled(store.isWorking)
            .help(String(localized: "重新读取台灯设置"))
        }
    }

    private var offlineHint: some View {
        HStack(spacing: 6) {
            Image(systemName: "wifi.slash")
                .scaledFont(size: 11, weight: .semibold)
            Text(String(localized: "台灯未连接，暂时无法读取或修改专属设置"))
                .scaledFont(size: 11.5)
            Spacer(minLength: 0)
        }
        .foregroundStyle(.orange)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.orange.opacity(0.1))
        }
    }

    // MARK: - lamp38: 渐变时间

    private func gradientSection(_ capability: LightGradientTimeCapability) -> some View {
        sectionCard(title: String(localized: "开关灯渐变"), icon: "sun.horizon.fill", accent: MiBarDesign.Palette.lamp) {
            if let on = store.state.onGradientTime, let off = store.state.offGradientTime {
                gradientRow(title: String(localized: "开灯渐变"), value: on, range: capability.range, isEnabled: !isBusy) { newValue in
                    Task { await store.setGradientTime(on: newValue) }
                }
                SettingsDivider()
                gradientRow(title: String(localized: "关灯渐变"), value: off, range: capability.range, isEnabled: !isBusy) { newValue in
                    Task { await store.setGradientTime(off: newValue) }
                }
                Text(String(localized: "0–5 秒，步进 0.5 秒；时间越短开关灯变化越迅速。"))
                    .scaledFont(size: 10.5)
                    .foregroundStyle(.tertiary)
            } else {
                missingHint(String(localized: "未读取到渐变时间设置"))
            }
        }
    }

    private func gradientRow(
        title: String,
        value: Double,
        range: ClosedRange<Double>,
        isEnabled: Bool,
        onChange: @escaping (Double) -> Void
    ) -> some View {
        let step = 0.5
        let canDecrease = value > range.lowerBound + 0.001
        let canIncrease = value < range.upperBound - 0.001
        return HStack(spacing: 6) {
            Text(title)
                .scaledFont(size: 12)
                .foregroundStyle(.primary)
            Spacer(minLength: 6)
            Text(String(format: String(localized: "%.1f 秒"), value))
                .scaledFont(size: 12, weight: .medium, design: .rounded)
                .monospacedDigit()
                .foregroundStyle(.primary)
                .frame(minWidth: 48, alignment: .trailing)
            HStack(spacing: 2) {
                Button {
                    onChange(value - step)
                } label: {
                    Image(systemName: "minus")
                        .scaledFont(size: 10, weight: .semibold)
                        .frame(width: 22, height: 22)
                        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.primary.opacity(0.06)))
                }
                .buttonStyle(.plain)
                .disabled(!isEnabled || !canDecrease)

                Button {
                    onChange(value + step)
                } label: {
                    Image(systemName: "plus")
                        .scaledFont(size: 10, weight: .semibold)
                        .frame(width: 22, height: 22)
                        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.primary.opacity(0.06)))
                }
                .buttonStyle(.plain)
                .disabled(!isEnabled || !canIncrease)
            }
            .opacity(isEnabled ? 1 : 0.4)
        }
    }

    // MARK: - lamp38: 上电默认状态

    private func powerOnSection(_ capability: LightPowerOnStateCapability) -> some View {
        sectionCard(title: String(localized: "上电默认状态"), icon: "power", accent: MiBarDesign.Palette.lamp) {
            if let current = store.state.powerOnState {
                MiBarSegmentedPicker(
                    options: capability.options.map(\.id),
                    selection: Binding(
                        get: { current },
                        set: { newValue in
                            Task { await store.setPowerOnState(newValue) }
                        }
                    ),
                    isEnabled: !isBusy,
                    title: { id in
                        capability.options.first(where: { $0.id == id })?.title ?? ""
                    }
                )
            } else {
                missingHint(String(localized: "未读取到上电默认状态"))
            }
        }
    }

    // MARK: - lamp38: 专注模式

    private func focusSection(_ capability: LightFocusModeCapability) -> some View {
        sectionCard(title: String(localized: "专注模式"), icon: "timer", accent: MiBarDesign.Palette.warning) {
            if let enabled = store.state.focusModeEnabled,
               let focus = store.state.focusMinutes,
               let rest = store.state.restMinutes,
               let recycle = store.state.focusRecycleCount {
                HStack {
                    Text(String(localized: "开启专注模式"))
                        .scaledFont(size: 12)
                        .foregroundStyle(.primary)
                    Spacer()
                    Toggle(isOn: Binding(
                        get: { enabled },
                        set: { newValue in
                            Task { await store.setFocusMode(enabled: newValue) }
                        }
                    )) {
                        EmptyView()
                    }
                    .labelsHidden()
                    .accessibilityLabel(String(localized: "开启专注模式"))
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .disabled(isBusy)
                }
                SettingsDivider()
                stepperRow(
                    title: String(localized: "专注时长"),
                    value: focus,
                    range: capability.focusTimeRange,
                    valueText: String(localized: "\(focus) 分钟"),
                    isEnabled: !isBusy
                ) { newValue in
                    Task { await store.setFocusMode(focusMinutes: newValue) }
                }
                SettingsDivider()
                stepperRow(
                    title: String(localized: "休息时长"),
                    value: rest,
                    range: capability.restTimeRange,
                    valueText: String(localized: "\(rest) 分钟"),
                    isEnabled: !isBusy
                ) { newValue in
                    Task { await store.setFocusMode(restMinutes: newValue) }
                }
                SettingsDivider()
                stepperRow(
                    title: String(localized: "循环次数"),
                    value: recycle,
                    range: capability.recycleRange,
                    valueText: String(localized: "\(recycle) 次"),
                    isEnabled: !isBusy
                ) { newValue in
                    Task { await store.setFocusMode(recycleCount: newValue) }
                }
                Text(String(localized: "专注模式由台灯固件执行，本应用仅同步配置。"))
                    .scaledFont(size: 10.5)
                    .foregroundStyle(.tertiary)
            } else {
                missingHint(String(localized: "未读取到专注模式设置"))
            }
        }
    }

    // MARK: - lamp38: 设备端动作

    private func actionSection(_ action: LightDeviceAction) -> some View {
        sectionCard(title: String(localized: "设备端动作"), icon: "bolt.fill", accent: MiBarDesign.Palette.preference) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(String(localized: "设备端开关（toggle）"))
                        .scaledFont(size: 12)
                        .foregroundStyle(.primary)
                    Text(String(localized: "直接发送 miIO action 报文，用于验证固件支持"))
                        .scaledFont(size: 10.5)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 6)
                Button {
                    Task { await store.performDeviceAction(action.id) }
                } label: {
                    Text(String(localized: "执行"))
                        .scaledFont(size: 11.5, weight: .medium)
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Capsule(style: .continuous).fill(Color.accentColor.opacity(0.1)))
                }
                .buttonStyle(.plain)
                .disabled(isBusy)
            }
        }
    }

    // MARK: - lamp22: vendor 能力

    @ViewBuilder
    private func vendorSections(_ vendor: LightVendorCapability) -> some View {
        if vendor.saveStatePiid != nil {
            sectionCard(title: String(localized: "断电记忆"), icon: "memorychip", accent: MiBarDesign.Palette.info) {
                if let enabled = store.state.saveStateEnabled {
                    HStack {
                        Text(String(localized: "保存当前灯光状态"))
                            .scaledFont(size: 12)
                            .foregroundStyle(.primary)
                        Spacer()
                        Toggle(isOn: Binding(
                            get: { enabled },
                            set: { newValue in
                                Task { await store.setSaveState(newValue) }
                            }
                        )) {
                            EmptyView()
                        }
                        .labelsHidden()
                        .accessibilityLabel(String(localized: "保存当前灯光状态"))
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .disabled(isBusy)
                    }
                } else {
                    missingHint(String(localized: "未读取到断电记忆设置"))
                }
            }
        }

        if let doubleClick = vendor.doubleClick {
            sectionCard(title: String(localized: "双击行为"), icon: "cursorarrow.click.2", accent: MiBarDesign.Palette.info) {
                if let enabled = store.state.doubleClickEnabled, let mode = store.state.doubleClickMode {
                    HStack {
                        Text(String(localized: "启用双击功能"))
                            .scaledFont(size: 12)
                            .foregroundStyle(.primary)
                        Spacer()
                        Toggle(isOn: Binding(
                            get: { enabled },
                            set: { newValue in
                                Task { await store.setDoubleClick(enabled: newValue) }
                            }
                        )) {
                            EmptyView()
                        }
                        .labelsHidden()
                        .accessibilityLabel(String(localized: "启用双击功能"))
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .disabled(isBusy)
                    }
                    SettingsDivider()
                    MiBarSegmentedPicker(
                        options: [doubleClick.pomodoroValue, doubleClick.delayOffValue],
                        selection: Binding(
                            get: { mode },
                            set: { newValue in
                                Task { await store.setDoubleClick(mode: newValue) }
                            }
                        ),
                        isEnabled: !isBusy,
                        title: { value in
                            value == doubleClick.pomodoroValue
                                ? String(localized: "番茄钟")
                                : String(localized: "延时关灯")
                        }
                    )
                } else {
                    missingHint(String(localized: "未读取到双击行为设置"))
                }
            }
        }

        if let pomodoro = vendor.pomodoro {
            sectionCard(title: String(localized: "设备端番茄钟"), icon: "timer.circle", accent: MiBarDesign.Palette.info) {
                if let enabled = store.state.pomodoroEnabled,
                   let work = store.state.pomodoroWorkMinutes,
                   let rest = store.state.pomodoroBreakMinutes {
                    HStack {
                        Text(String(localized: "启用番茄钟"))
                            .scaledFont(size: 12)
                            .foregroundStyle(.primary)
                        Spacer()
                        Toggle(isOn: Binding(
                            get: { enabled },
                            set: { newValue in
                                Task { await store.setPomodoro(enabled: newValue) }
                            }
                        )) {
                            EmptyView()
                        }
                        .labelsHidden()
                        .accessibilityLabel(String(localized: "启用番茄钟"))
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .disabled(isBusy)
                    }
                    SettingsDivider()
                    stepperRow(
                        title: String(localized: "工作时长"),
                        value: work,
                        range: pomodoro.workRange,
                        valueText: String(localized: "\(work) 分钟"),
                        isEnabled: !isBusy
                    ) { newValue in
                        Task { await store.setPomodoro(workMinutes: newValue) }
                    }
                    SettingsDivider()
                    stepperRow(
                        title: String(localized: "休息时长"),
                        value: rest,
                        range: pomodoro.breakRange,
                        valueText: String(localized: "\(rest) 分钟"),
                        isEnabled: !isBusy
                    ) { newValue in
                        Task { await store.setPomodoro(breakMinutes: newValue) }
                    }
                } else {
                    missingHint(String(localized: "未读取到番茄钟设置"))
                }
            }
        }

        if !vendor.customModes.isEmpty {
            customModesSection(vendor)
        }
    }

    private func customModesSection(_ vendor: LightVendorCapability) -> some View {
        sectionCard(title: String(localized: "自定义模式"), icon: "slider.horizontal.2.square", accent: MiBarDesign.Palette.preference) {
            if let modes = store.state.customModes, !modes.isEmpty {
                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                        isCustomModesExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(isCustomModesExpanded ? String(localized: "收起 My Mode 1–\(modes.count)") : String(localized: "编辑 My Mode 1–\(modes.count)"))
                            .scaledFont(size: 12, weight: .medium)
                            .foregroundStyle(.primary)
                        Spacer()
                        Image(systemName: isCustomModesExpanded ? "chevron.up" : "chevron.down")
                            .scaledFont(size: 10, weight: .semibold)
                            .foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if isCustomModesExpanded {
                    ForEach(vendor.customModes) { capability in
                        if let current = modes.first(where: { $0.id == capability.id }) {
                            customModeEditor(capability: capability, current: current)
                        }
                    }
                    Text(String(localized: "仅保存自定义模式预设值；激活方式待真机验证。"))
                        .scaledFont(size: 10.5)
                        .foregroundStyle(.tertiary)
                }
            } else {
                missingHint(String(localized: "未读取到自定义模式设置"))
            }
        }
    }

    private func customModeEditor(capability: LightCustomModeCapability, current: LightCustomModeState) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(String(localized: "模式 \(capability.id)"))
                .scaledFont(size: 11.5, weight: .semibold)
                .foregroundStyle(.secondary)
            stepperRow(
                title: String(localized: "亮度"),
                value: current.brightness,
                range: capability.brightnessRange,
                valueText: "\(current.brightness)%",
                isEnabled: !isBusy
            ) { newValue in
                Task {
                    await store.setCustomMode(
                        id: capability.id,
                        brightness: newValue
                    )
                }
            }
            SettingsDivider()
            stepperRow(
                title: String(localized: "色温"),
                value: current.temperature,
                range: capability.temperatureRange,
                step: 100,
                valueText: "\(current.temperature)K",
                isEnabled: !isBusy
            ) { newValue in
                Task {
                    await store.setCustomMode(
                        id: capability.id,
                        temperature: newValue
                    )
                }
            }
        }
        .padding(.top, 2)
    }

    // MARK: - Shared Components

    private func sectionCard<Content: View>(
        title: String,
        icon: String,
        accent: Color = Color.accentColor,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .scaledFont(size: 12, weight: .semibold)
                .foregroundStyle(.secondary)
                .padding(.leading, 4)
            VStack(alignment: .leading, spacing: 10) {
                content()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                SettingsCardBackground()
            }
        }
    }

    private func missingHint(_ text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "questionmark.circle")
                .scaledFont(size: 11)
            Text(text)
                .scaledFont(size: 11)
            Spacer(minLength: 4)
            Button(String(localized: "重试")) {
                Task { await store.refresh() }
            }
            .buttonStyle(.plain)
            .scaledFont(size: 11, weight: .medium)
            .foregroundStyle(Color.accentColor)
            .disabled(store.isWorking)
        }
        .foregroundStyle(.secondary)
    }

    private func stepperRow(
        title: String,
        value: Int,
        range: ClosedRange<Int>,
        step: Int = 1,
        valueText: String,
        isEnabled: Bool,
        onChange: @escaping (Int) -> Void
    ) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .scaledFont(size: 12)
                .foregroundStyle(.primary)
            Spacer(minLength: 6)
            Text(valueText)
                .scaledFont(size: 12, weight: .medium, design: .rounded)
                .monospacedDigit()
                .foregroundStyle(.primary)
                .frame(minWidth: 48, alignment: .trailing)
            HStack(spacing: 2) {
                Button {
                    onChange(max(range.lowerBound, value - step))
                } label: {
                    Image(systemName: "minus")
                        .scaledFont(size: 10, weight: .semibold)
                        .frame(width: 22, height: 22)
                        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.primary.opacity(0.06)))
                }
                .buttonStyle(.plain)
                .disabled(!isEnabled || value <= range.lowerBound)

                Button {
                    onChange(min(range.upperBound, value + step))
                } label: {
                    Image(systemName: "plus")
                        .scaledFont(size: 10, weight: .semibold)
                        .frame(width: 22, height: 22)
                        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.primary.opacity(0.06)))
                }
                .buttonStyle(.plain)
                .disabled(!isEnabled || value >= range.upperBound)
            }
            .opacity(isEnabled ? 1 : 0.4)
        }
    }
}
