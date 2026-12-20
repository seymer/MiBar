import SwiftUI

/// 菜单栏显示与外观设置页：图标样式、开灯配色、温湿度摘要格式与延时倒计时。
struct MenuBarPreferencesView: View {
    @Bindable var thermometerStore: ThermometerStore
    let preferencesStore: MenuBarPreferencesStore
    let onBack: () -> Void
    var showsBackButton: Bool = true

    @State private var isBackHovered = false

    private var preferences: MenuBarPreferences {
        preferencesStore.preferences
    }

    private var syncStore: PreferencesSyncStore {
        .shared
    }

    var body: some View {
        Group {
            if showsBackButton {
                VStack(alignment: .leading, spacing: 12) {
                    headerBar
                    ScrollView(.vertical, showsIndicators: false) {
                        sections
                    }
                    .frame(maxHeight: 420)
                }
            } else {
                sections
            }
        }
        .task {
            syncStore.refreshAvailability()
        }
    }

    private var sections: some View {
        VStack(alignment: .leading, spacing: 12) {
            thermometerSection
            iconSection
            delaySection
            syncSection
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 12) {
            Button {
                withAnimation { onBack() }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 12, weight: .semibold))
                    Text(String(localized: "列表"))
                        .font(.system(size: 13, weight: .medium))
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

            Text(String(localized: "菜单栏显示与外观"))
                .font(.system(size: 14.5, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)

            Spacer(minLength: 4)

            Color.clear.frame(width: 52, height: 32)
        }
    }

    // MARK: - 温湿度摘要

    private var thermometerSection: some View {
        sectionCard(title: String(localized: "温湿度摘要"), icon: "thermometer.medium", accent: MiBarDesign.Palette.thermometer) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(String(localized: "在菜单栏显示主设备温湿度"))
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.primary)
                    Text(String(localized: "在顶部状态栏图标旁常驻呈现温湿度数值"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 6)
                Toggle("", isOn: Binding(
                    get: { thermometerStore.configuration.showInMenuBar },
                    set: { newValue in
                        var updated = thermometerStore.configuration
                        updated.showInMenuBar = newValue
                        thermometerStore.configuration = updated
                        LocalConfigStore.saveThermometerConfig(updated)
                    }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
            }

            HStack(spacing: 12) {
                Text(String(localized: "摘要格式"))
                    .font(.system(size: 12))
                    .foregroundStyle(thermometerStore.configuration.showInMenuBar ? .primary : .secondary)
                Spacer(minLength: 6)
                Picker(String(localized: "摘要格式"), selection: Binding(
                    get: { preferences.thermometerFormat },
                    set: { newValue in
                        preferencesStore.update { $0.thermometerFormat = newValue }
                    }
                )) {
                    ForEach(ThermometerMenuBarFormat.allCases) { format in
                        Text(format.title).tag(format)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .controlSize(.small)
                .frame(width: 170)
                .disabled(!thermometerStore.configuration.showInMenuBar)
            }

            Text(String(localized: "示例：\(sampleSummary)"))
                .font(.system(size: 10.5, design: .rounded))
                .foregroundStyle(.tertiary)
        }
    }

    private var sampleSummary: String {
        let sample = ThermometerReading(temperature: 24.5, humidity: 55, battery: 80)
        let text = sample.menuBarSummary(format: preferences.thermometerFormat)
        return text.isEmpty ? "--" : text
    }

    // MARK: - 图标与配色

    private var iconSection: some View {
        sectionCard(title: String(localized: "菜单栏图标"), icon: "lightbulb", accent: MiBarDesign.Palette.lamp) {
            HStack(spacing: 12) {
                Text(String(localized: "图标样式"))
                    .font(.system(size: 12))
                    .foregroundStyle(.primary)
                Spacer(minLength: 6)
                Picker(String(localized: "图标样式"), selection: Binding(
                    get: { preferences.iconStyle },
                    set: { newValue in
                        preferencesStore.update { $0.iconStyle = newValue }
                    }
                )) {
                    ForEach(MenuBarIconStyle.allCases) { style in
                        Text(style.title).tag(style)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .controlSize(.small)
                .frame(width: 170)
            }

            HStack(spacing: 12) {
                Text(String(localized: "开灯配色"))
                    .font(.system(size: 12))
                    .foregroundStyle(.primary)
                Spacer(minLength: 6)
                HStack(spacing: 4) {
                    ForEach(MenuBarActiveColor.allCases) { color in
                        Button {
                            preferencesStore.update { $0.activeColor = color }
                        } label: {
                            Circle()
                                .fill(color.swatchColor)
                                .frame(width: 16, height: 16)
                                .overlay {
                                    Circle()
                                        .strokeBorder(Color.primary.opacity(0.16), lineWidth: 0.8)
                                }
                                .overlay {
                                    if preferences.activeColor == color {
                                        Circle()
                                            .strokeBorder(Color.primary.opacity(0.85), lineWidth: 1.5)
                                            .padding(-3)
                                    }
                                }
                                .frame(width: 26, height: 26)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .help(color.title)
                        .accessibilityLabel(color.title)
                    }
                }
            }

            Text(String(localized: "仅影响菜单栏开灯时的图标颜色；关灯时始终跟随系统深浅色。"))
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - 延时倒计时

    private var delaySection: some View {
        sectionCard(title: String(localized: "延时关灯"), icon: "timer", accent: MiBarDesign.Palette.warning) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(String(localized: "在菜单栏显示剩余分钟"))
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.primary)
                    Text(String(localized: "延时关灯开启时在图标旁显示剩余时间"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 6)
                Toggle("", isOn: Binding(
                    get: { preferences.showDelayCountdown },
                    set: { newValue in
                        preferencesStore.update { $0.showDelayCountdown = newValue }
                    }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
            }

            Text(String(localized: "延时剩余超过 1 分钟时，会在结束前 1 分钟发送本地通知提醒；取消延时或提前关灯会自动撤销。"))
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - 跨设备同步

    private var syncSection: some View {
        sectionCard(title: String(localized: "跨设备同步"), icon: "icloud", accent: MiBarDesign.Palette.info) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(String(localized: "iCloud 偏好同步"))
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(syncStore.isCloudAvailable ? .primary : .secondary)
                    Text(syncStatusText)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 6)
                Toggle("", isOn: Binding(
                    get: { syncStore.isEnabled && syncStore.isCloudAvailable },
                    set: { syncStore.setEnabled($0) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .disabled(!syncStore.isCloudAvailable)
            }

            Text(String(localized: "仅同步菜单栏显示偏好与全局快捷键；不包含台灯 Token、设备 IP、温湿度计密钥与历史数据。"))
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var syncStatusText: String {
        switch syncStore.state {
        case .unavailable:
            return String(localized: "当前构建未启用 iCloud 能力，偏好同步不可用")
        case .disabled:
            return String(localized: "已关闭")
        case .enabled(let lastSyncedAt):
            if let lastSyncedAt {
                return String(localized: "已开启 · 最近同步 \(lastSyncedAt.formatted(date: .omitted, time: .shortened))")
            }
            return String(localized: "已开启")
        }
    }

    // MARK: - Shared Components

    private func sectionCard<Content: View>(
        title: String,
        icon: String,
        accent: Color = Color.accentColor,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(accent.opacity(0.13))
                    Image(systemName: icon)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(accent)
                }
                .frame(width: 24, height: 24)
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.primary)
            }
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            SettingsCardBackground(tint: accent)
        }
        .overlay {
            RoundedRectangle(cornerRadius: MiBarDesign.Radius.large, style: .continuous)
                .strokeBorder(accent.opacity(0.15), lineWidth: 0.8)
        }
    }
}

private extension MenuBarActiveColor {
    /// 设置页色板展示用颜色（与 AppDelegate 菜单栏图标配色一致）。
    var swatchColor: Color {
        switch self {
        case .warm: return Color(red: 1.0, green: 0.74, blue: 0.16)
        case .amber: return Color(red: 1.0, green: 0.62, blue: 0.10)
        case .blue: return Color(red: 0.30, green: 0.68, blue: 1.0)
        case .green: return Color(red: 0.30, green: 0.82, blue: 0.62)
        }
    }
}
