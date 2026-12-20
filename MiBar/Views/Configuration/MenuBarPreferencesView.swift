import SwiftUI

/// 菜单栏与外观设置页：应用外观、菜单栏显示与同步偏好。
struct MenuBarPreferencesView: View {
    @Bindable var thermometerStore: ThermometerStore
    let preferencesStore: MenuBarPreferencesStore
    let onBack: () -> Void
    var showsBackButton: Bool = true

    @State private var isBackHovered = false
    @State private var appPreferences = AppPreferencesStore.shared

    /// 同一页所有右侧控件共用宽度，避免“摘要格式 / 图标样式 / 开灯配色”各自为政。
    private let controlWidth: CGFloat = 170
    private let labelWidth: CGFloat = 210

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
            appearanceSection
            menuBarDisplaySection
            syncPreferencesSection
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - 应用外观

    private var appearanceSection: some View {
        sectionCard(title: String(localized: "应用外观"), icon: "circle.lefthalf.filled", accent: MiBarDesign.Palette.preference) {
            settingRow(title: String(localized: "深浅色")) {
                Picker(String(localized: "应用外观"), selection: Binding(
                    get: { appPreferences.appearance },
                    set: { appPreferences.setAppearance($0) }
                )) {
                    ForEach(AppAppearance.allCases) { appearance in
                        Text(appearance.title).tag(appearance)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .controlSize(.small)
            }

            settingFootnote(String(localized: "覆盖系统深浅色设置，立即作用于菜单栏面板与设置窗口。"))
        }
    }

    // MARK: - 菜单栏显示

    private var menuBarDisplaySection: some View {
        sectionCard(title: String(localized: "菜单栏显示"), icon: "menubar.rectangle", accent: MiBarDesign.Palette.lamp) {
            settingRow(title: String(localized: "图标样式")) {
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
            }

            settingRow(title: String(localized: "开灯配色")) {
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

            settingRow(
                title: String(localized: "在菜单栏显示主设备温湿度"),
                subtitle: String(localized: "在顶部状态栏图标旁常驻呈现温湿度数值"),
                controlAlignment: .trailing
            ) {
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

            settingRow(
                title: String(localized: "摘要格式"),
                isDisabled: !thermometerStore.configuration.showInMenuBar
            ) {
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
                .disabled(!thermometerStore.configuration.showInMenuBar)
            }

            settingFootnote(String(localized: "示例：\(sampleSummary)"))

            settingRow(
                title: String(localized: "在菜单栏显示剩余分钟"),
                subtitle: String(localized: "延时关灯开启时在图标旁显示剩余时间"),
                controlAlignment: .trailing
            ) {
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

            settingFootnote(String(localized: "延时剩余超过 1 分钟时，会在结束前 1 分钟发送本地通知提醒；取消延时或提前关灯会自动撤销。"))
        }
    }

    // MARK: - 同步与偏好

    private var syncPreferencesSection: some View {
        sectionCard(title: String(localized: "同步与偏好"), icon: "arrow.triangle.2.circlepath", accent: MiBarDesign.Palette.info) {
            settingRow(
                title: String(localized: "自动同步间隔"),
                subtitle: String(localized: "让菜单栏图标与面板反映设备按键或米家 App 的改动")
            ) {
                Picker(String(localized: "自动同步间隔"), selection: Binding(
                    get: { appPreferences.backgroundSyncInterval },
                    set: { appPreferences.setBackgroundSyncInterval($0) }
                )) {
                    ForEach(BackgroundSyncInterval.allCases) { interval in
                        Text(interval.title).tag(interval)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .controlSize(.small)
            }

            settingFootnote(String(localized: "连续失败时会自动退避到 15/30 秒；实时模式会增加局域网请求与功耗。"))

            settingRow(
                title: String(localized: "iCloud 偏好同步"),
                subtitle: syncStatusText,
                controlAlignment: .trailing
            ) {
                Toggle("", isOn: Binding(
                    get: { syncStore.isEnabled && syncStore.isCloudAvailable },
                    set: { syncStore.setEnabled($0) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .disabled(!syncStore.isCloudAvailable)
            }

            settingFootnote(String(localized: "仅同步菜单栏显示偏好与全局快捷键；不包含台灯 Token、设备 IP、温湿度计密钥与历史数据。"))
        }
    }

    private var sampleSummary: String {
        let sample = ThermometerReading(temperature: 24.5, humidity: 55, battery: 80)
        let text = sample.menuBarSummary(format: preferences.thermometerFormat)
        return text.isEmpty ? "--" : text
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

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 12) {
            Button {
                withAnimation { onBack() }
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

            Text(String(localized: "菜单栏显示与外观"))
                .scaledFont(size: 14.5, weight: .semibold)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)

            Spacer(minLength: 4)

            Color.clear.frame(width: 52, height: 32)
        }
    }

    // MARK: - Shared Components

    private func settingRow<Control: View>(
        title: String,
        subtitle: String? = nil,
        isDisabled: Bool = false,
        controlAlignment: Alignment = .leading,
        @ViewBuilder control: () -> Control
    ) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .scaledFont(size: subtitle == nil ? 12 : 12.5, weight: subtitle == nil ? .regular : .medium)
                    .foregroundStyle(.primary)
                if let subtitle {
                    Text(subtitle)
                        .scaledFont(size: 10.5)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(width: labelWidth, alignment: .leading)

            Spacer(minLength: 6)

            control()
                .frame(width: controlWidth, alignment: controlAlignment)
                .frame(height: 28)
                .disabled(isDisabled)
        }
        .opacity(isDisabled ? 0.6 : 1)
    }

    private func settingFootnote(_ text: String) -> some View {
        Text(text)
            .scaledFont(size: 10.5)
            .foregroundStyle(.tertiary)
            .fixedSize(horizontal: false, vertical: true)
    }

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
                        .scaledFont(size: 12, weight: .semibold)
                        .foregroundStyle(accent)
                }
                .frame(width: 24, height: 24)
                Text(title)
                    .scaledFont(size: 12.5, weight: .semibold)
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
