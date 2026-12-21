import AppKit
import SwiftUI

/// 菜单栏弹窗主视图：轻量快捷控制当前台灯、温湿度摘要与分组快捷开关；复杂设置统一进入独立设置窗口。
struct LightMenuView: View {
    @Bindable var manager: LampManager
    @Bindable var thermometerStore: ThermometerStore
    @State private var isShowingAbout = false

    /// 构建菜单栏弹窗：macOS 26+ 用系统原生毛玻璃窗口承载内容。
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

    /// 紧凑原生菜单基底，支持自动根据内容收缩高度。
    private var menuBase: some View {
        VStack(spacing: 0) {
            if let store = manager.selectedLamp, store.isConfigured {
                mainControlView(store: store)
            } else {
                onboardingView
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 12)
        .frame(width: MenuBarWindowSizing.menuWidth)
        .fixedSize(horizontal: false, vertical: true)
        .overlay {
            if isShowingAbout {
                AboutModal(onDismiss: { isShowingAbout = false })
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
        }
        .animation(.spring(response: 0.28, dampingFraction: 0.84), value: isShowingAbout)
        .animation(.spring(response: 0.28, dampingFraction: 0.84), value: manager.selectedLampID)
        .animation(.spring(response: 0.28, dampingFraction: 0.84), value: manager.lamps.count)
        .animation(.spring(response: 0.28, dampingFraction: 0.84), value: manager.selectedLamp?.state.isOn)
        .animation(.spring(response: 0.28, dampingFraction: 0.84), value: manager.groupCommandActivity?.id)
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
                .overlay {
                    Circle().strokeBorder(Color.orange.opacity(0.18), lineWidth: 0.8)
                }

            Text(String(localized: "尚未添加台灯"))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)

            Text(String(localized: "在设置中添加米家台灯（米家扫码或手动填写 IP + Token），即可在菜单栏快速控制。"))
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Button(String(localized: "打开设置")) {
                    SettingsWindowController.shared.show(tab: .lamps)
                }
                .buttonStyle(MiBarPrimaryButtonStyle())

                Button(String(localized: "扫码添加")) {
                    SettingsWindowController.shared.show(tab: .lamps, cloudImport: true)
                }
                .buttonStyle(MiBarSecondaryButtonStyle())
            }
            .padding(.top, 4)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 18)
        .background {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color.orange.opacity(0.10), Color.clear],
                                startPoint: .top,
                                endPoint: .center
                            )
                        )
                }
        }
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.16), lineWidth: 0.8)
        }
    }

    // MARK: - Main Control View

    private func mainControlView(store: LightStore) -> some View {
        VStack(spacing: 12) {
            if manager.lamps.count > 1 || !manager.groups.isEmpty {
                switcherBar
            }

            // MARK: - Minimal Status Header
            LightMenuHeaderView(store: store)

            statusPill(store: store)

            if store.isDeviceOffline && !store.isWorking {
                offlineBanner(store: store)
            }

            if !manager.groups.isEmpty {
                groupQuickStrip
            }

            // MARK: - HomeView Bento Hero Grid (Thermometer + Light Power)
            ThermometerDashboardView(store: store, thermometerStore: thermometerStore)

            // MARK: - Lighting Sliders Glass Card
            lightingControlCard(store: store)

            // MARK: - HomeView Squircle Mode Tiles
            LightMenuModesSection(store: store)

            // MARK: - Compact Utility Bar Footer
            LightMenuFooterView(
                store: store,
                onOpenSettings: { SettingsWindowController.shared.show(tab: .general) },
                isShowingAbout: $isShowingAbout
            )
            .padding(.top, 2)
        }
    }

    // MARK: - Lamp Switcher

    private var switcherBar: some View {
        HStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(manager.lamps, id: \.lampID) { lamp in
                        let isSelected = lamp.lampID == manager.selectedLampID
                        Button {
                            manager.selectLamp(lamp.lampID)
                        } label: {
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(lamp.isConfigured
                                        ? (lamp.state.isOn ? Color.orange : Color.secondary.opacity(0.45))
                                        : Color.orange.opacity(0.35))
                                    .frame(width: 5, height: 5)
                                Text(lamp.displayName)
                                    .font(.system(size: 10.5, weight: isSelected ? .semibold : .regular))
                                    .foregroundStyle(isSelected ? .primary : .secondary)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background {
                                Capsule(style: .continuous)
                                    .fill(isSelected ? Color.primary.opacity(0.10) : Color.clear)
                            }
                            .overlay {
                                Capsule(style: .continuous)
                                    .strokeBorder(
                                        isSelected ? Color.primary.opacity(0.18) : Color.primary.opacity(0.06),
                                        lineWidth: 0.7
                                    )
                            }
                            .contentShape(Capsule(style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .help(lamp.isConfigured ? lamp.displayName : String(localized: "\(lamp.displayName)（未配置）"))
                    }
                }
            }

            Button {
                SettingsWindowController.shared.show(tab: .lamps)
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(Color.primary.opacity(0.05)))
            }
            .buttonStyle(.plain)
            .help(String(localized: "管理台灯与分组"))
        }
    }

    // MARK: - Group Quick Strip

    private var groupQuickStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(manager.groups) { group in
                    let members = manager.lamps(in: group).filter(\.isConfigured)
                    let anyOn = members.contains(where: { $0.state.isOn })
                    Button {
                        Task { await manager.applyGroupCommand(.power(!anyOn), to: group.id) }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "square.stack.3d.up.fill")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(anyOn ? .orange : .secondary)
                            Text(group.name)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Text("\(members.count)")
                                .font(.system(size: 9, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(.ultraThinMaterial)
                                .overlay {
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(anyOn ? Color.orange.opacity(0.10) : Color.primary.opacity(0.03))
                                }
                        }
                        .overlay {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(
                                    anyOn ? Color.orange.opacity(0.25) : Color.primary.opacity(0.08),
                                    lineWidth: 0.7
                                )
                        }
                        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(members.isEmpty)
                    .help(anyOn
                        ? String(localized: "关闭 \(group.name) 内全部台灯")
                        : String(localized: "开启 \(group.name) 内全部台灯"))
                }
            }
        }
    }

    // MARK: - Offline Banner

    private func offlineBanner(store: LightStore) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "wifi.slash")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.orange)

            VStack(alignment: .leading, spacing: 1) {
                Text(String(localized: "台灯离线，可能 IP 已变化"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(String(localized: "可在局域网内自动查找并更新 IP"))
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Button {
                Task { await store.discoverAndUpdateHost() }
            } label: {
                HStack(spacing: 4) {
                    if store.isDiscovering {
                        ProgressView()
                            .controlSize(.mini)
                            .scaleEffect(0.7)
                    }
                    Text(store.isDiscovering ? String(localized: "查找中…") : String(localized: "查找设备"))
                        .font(.system(size: 10.5, weight: .medium))
                        .lineLimit(1)
                }
                .foregroundStyle(.orange)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background {
                    Capsule(style: .continuous)
                        .fill(Color.orange.opacity(0.14))
                }
                .contentShape(Capsule(style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(store.isDiscovering || store.isWorking)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.orange.opacity(0.08))
                }
        }
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.22), lineWidth: 0.8)
        }
    }

    // MARK: - Lighting Control Bento Card

    private func lightingControlCard(store: LightStore) -> some View {
        VStack(spacing: 14) {
            brightnessSection(store: store)
            temperatureSection(store: store)
            if store.supportsDelayOff {
                Divider()
                    .overlay(Color.primary.opacity(0.08))
                LightDelayOffRow(store: store)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 12)
        .background {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color.primary.opacity(0.03))
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color.white.opacity(0.14), Color.clear],
                                startPoint: .top,
                                endPoint: .center
                            )
                        )
                }
                .overlay {
                    if store.state.isOn {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [lightTintColor(store: store).opacity(0.16), Color.clear],
                                    startPoint: .top,
                                    endPoint: .center
                                )
                            )
                    }
                }
        }
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.primary.opacity(0.13), Color.primary.opacity(0.04)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.85
                )
        }
    }

    // MARK: - Brightness Section

    private func brightnessSection(store: LightStore) -> some View {
        LightControlCapsuleSlider.brightness(
            value: Binding(
                get: {
                    Double(store.state.brightness)
                },
                set: {
                    store.state.brightness = min(max(Int($0.rounded()), 1), 100)
                }
            ),
            systemImage: brightnessIcon(store: store),
            isEnabled: store.state.isOn,
            onChanged: { newValue in
                store.scheduleBrightness(Int(newValue.rounded()))
            }
        )
        .help(String(localized: "调节亮度（↑ / ↓，每次 5%）"))
    }

    // MARK: - Temperature Section

    private func temperatureSection(store: LightStore) -> some View {
        let range = store.colorTemperatureRange
        let middle = range.lowerBound + (range.upperBound - range.lowerBound) / 2
        let presets = [range.lowerBound, middle, range.upperBound]
        let current = store.state.colorTemperature
        let nearest = presets.min { abs(current - $0) < abs(current - $1) } ?? middle
        return VStack(spacing: 6) {
            LightControlCapsuleSlider.colorTemperature(
                value: Binding(
                    get: {
                        Double(store.state.colorTemperature)
                    },
                    set: {
                        store.state.colorTemperature = min(
                            max(Int($0.rounded()), range.lowerBound),
                            range.upperBound
                        )
                    }
                ),
                range: Double(range.lowerBound)...Double(range.upperBound),
                isEnabled: store.state.isOn,
                onChanged: { newValue in
                    store.scheduleColorTemperature(
                        Int(newValue.rounded())
                    )
                }
            )
            .help(String(localized: "调节色温（← / →，每次 250K）"))

            HStack {
                colorTempPresetLabel(store: store, String(localized: "暖 \(range.lowerBound)K"), kelvin: range.lowerBound, isNearest: nearest == range.lowerBound)
                Spacer()
                colorTempPresetLabel(store: store, String(localized: "中性 \(middle)K"), kelvin: middle, isNearest: nearest == middle)
                Spacer()
                colorTempPresetLabel(store: store, String(localized: "冷 \(range.upperBound)K"), kelvin: range.upperBound, isNearest: nearest == range.upperBound)
            }
            .font(.system(size: 9.5))
        }
    }

    private func colorTempPresetLabel(
        store: LightStore,
        _ title: String,
        kelvin: Int,
        isNearest: Bool
    ) -> some View {
        // 始终高亮最接近当前色温的档位，避免出现三档全灰；K 值仍保留预设语义。
        return Button {
            guard store.state.isOn else { return }
            store.scheduleColorTemperature(kelvin)
        } label: {
            Text(title)
                .foregroundStyle(isNearest ? .primary : .secondary)
                .fontWeight(isNearest ? .semibold : .regular)
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background {
                    Capsule(style: .continuous)
                        .fill(Color.primary.opacity(isNearest ? 0.08 : 0))
                }
        }
        .buttonStyle(.plain)
        .disabled(!store.state.isOn)
        .help(String(localized: "切换到 \(title)"))
    }

    // MARK: - Unified Status Pill

    private enum MenuStatusItem {
        case group(name: String, completed: Int, total: Int)
        case busy(String)
        case delay(Int)

        var tint: Color {
            switch self {
            case .group, .busy: return MiBarDesign.Palette.info
            case .delay: return MiBarDesign.Palette.warning
            }
        }

        var icon: String {
            switch self {
            case .group: return "square.stack.3d.up"
            case .busy: return "arrow.triangle.2.circlepath"
            case .delay: return "timer"
            }
        }

        var title: String {
            switch self {
            case .group(let name, _, _): return String(localized: "分组执行中 · \(name)")
            case .busy(let text): return text
            case .delay(let minutes): return String(localized: "延时剩余 \(minutes) 分钟")
            }
        }

        var detail: String? {
            switch self {
            case .group(_, let completed, let total):
                return String(localized: "\(completed)/\(total) 盏")
            case .busy:
                return String(localized: "状态正在更新")
            case .delay:
                return String(localized: "到时自动关灯")
            }
        }

        var showsSpinner: Bool {
            switch self {
            case .group, .busy: return true
            case .delay: return false
            }
        }
    }

    private func currentStatus(store: LightStore) -> MenuStatusItem? {
        if let activity = manager.groupCommandActivity {
            return .group(name: activity.groupName, completed: activity.completed, total: activity.total)
        }
        if store.isWorking {
            return .busy(String(localized: "同步中"))
        }
        if store.state.delayEnabled {
            return .delay(max(store.state.delayRemainMinutes, 0))
        }
        return nil
    }

    @ViewBuilder
    private func statusPill(store: LightStore) -> some View {
        if let status = currentStatus(store: store) {
            HStack(spacing: 8) {
                ZStack {
                    if status.showsSpinner {
                        ProgressView()
                            .controlSize(.mini)
                            .scaleEffect(0.7)
                    } else {
                        Image(systemName: status.icon)
                            .font(.system(size: 11, weight: .semibold))
                    }
                }
                .foregroundStyle(status.tint)
                .frame(width: 18, height: 18)
                .background(Circle().fill(status.tint.opacity(0.14)))

                VStack(alignment: .leading, spacing: 1) {
                    Text(status.title)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if let detail = status.detail {
                        Text(detail)
                            .font(.system(size: 9.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 4)

                if case .group(let name, let completed, let total) = status {
                    Text("\(completed)/\(total)")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(status.tint)
                        .help(name)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background {
                Capsule(style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay {
                        Capsule(style: .continuous)
                            .fill(status.tint.opacity(0.08))
                    }
            }
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(status.tint.opacity(0.22), lineWidth: 0.8)
            }
            .transition(.opacity.combined(with: .move(edge: .top)))
            .accessibilityElement(children: .combine)
        }
    }

    // MARK: - Helpers

    /// 根据当前色温推导控制卡片的暖冷光色（与主看板磁贴一致）。
    private func lightTintColor(store: LightStore) -> Color {
        let range = store.colorTemperatureRange
        let span = Double(max(range.upperBound - range.lowerBound, 1))
        let ratio = Double(store.state.colorTemperature - range.lowerBound) / span
        if ratio < 0.35 {
            return MiBarDesign.Palette.lamp
        } else if ratio < 0.7 {
            return Color(red: 1.0, green: 0.78, blue: 0.38)
        } else {
            return MiBarDesign.Palette.lampCool
        }
    }

    private func brightnessIcon(store: LightStore) -> String {
        switch store.state.brightness {
        case 0..<25:
            return "sun.min"
        case 25..<70:
            return "sun.max"
        default:
            return "sun.max.fill"
        }
    }
}
