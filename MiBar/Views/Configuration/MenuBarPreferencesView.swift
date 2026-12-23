import SwiftUI

/// 菜单栏与外观设置页：应用外观、菜单栏显示与同步偏好。
struct MenuBarPreferencesView: View {
    @Bindable var thermometerStore: ThermometerStore
    let preferencesStore: MenuBarPreferencesStore
    let onBack: () -> Void
    var showsBackButton: Bool = true

    @State private var isBackHovered = false
    @State private var appPreferences = AppPreferencesStore.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 同一页所有右侧控件共用宽度，避免“摘要格式 / 图标样式 / 开灯配色”各自为政。
    private let controlWidth: CGFloat = 250
    private let labelWidth: CGFloat = 200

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
        VStack(alignment: .leading, spacing: 16) {
            appearanceAndIconSection
            menuBarInfoSection
            syncPreferencesSection
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - 主题与菜单栏图标（合并为一个卡片）

    private var appearanceAndIconSection: some View {
        sectionCard(title: String(localized: "主题与菜单栏图标"), icon: "circle.lefthalf.filled", accent: MiBarDesign.Palette.preference) {
            settingRow(title: String(localized: "深浅色")) {
                MiBarSegmentedPicker(
                    options: AppAppearance.allCases,
                    selection: Binding(
                        get: { appPreferences.appearance },
                        set: { appPreferences.setAppearance($0) }
                    ),
                    title: { $0.title }
                )
            }

            settingFootnote(String(localized: "覆盖系统深浅色设置，立即作用于菜单栏面板与设置窗口。"))

            SettingsDivider()

            settingRow(
                title: String(localized: "图标样式"),
                subtitle: preferences.iconStyle.title
            ) {
                MenuBarIconStylePicker(
                    selection: Binding(
                        get: { preferences.iconStyle },
                        set: { newValue in
                            preferencesStore.update { $0.iconStyle = newValue }
                        }
                    ),
                    activeColor: preferences.activeColor
                )
            }

            SettingsDivider()

            settingRow(title: String(localized: "开灯配色")) {
                HStack(spacing: 4) {
                    ForEach(MenuBarActiveColor.allCases) { color in
                        Button {
                            preferencesStore.update { $0.activeColor = color }
                        } label: {
                            Circle()
                                .fill(color.swatchColor)
                                .frame(width: 20, height: 20)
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
        }
    }

    // MARK: - 菜单栏信息

    private var menuBarInfoSection: some View {
        sectionCard(title: String(localized: "菜单栏信息"), icon: "text.badge.checkmark", accent: MiBarDesign.Palette.info) {
            settingRow(
                title: String(localized: "在菜单栏显示主设备温湿度"),
                subtitle: String(localized: "在顶部状态栏图标旁常驻呈现温湿度数值"),
                controlAlignment: .trailing
            ) {
                Toggle(isOn: Binding(
                    get: { thermometerStore.configuration.showInMenuBar },
                    set: { newValue in
                        var updated = thermometerStore.configuration
                        updated.showInMenuBar = newValue
                        thermometerStore.configuration = updated
                        LocalConfigStore.saveThermometerConfig(updated)
                        if newValue {
                            thermometerStore.restartScanning()
                        }
                    }
                )) {
                    EmptyView()
                }
                .labelsHidden()
                .accessibilityLabel(String(localized: "在菜单栏显示主设备温湿度"))
                .toggleStyle(.switch)
                .controlSize(.small)
            }

            SettingsDivider()

            settingRow(
                title: String(localized: "摘要格式"),
                isDisabled: !thermometerStore.configuration.showInMenuBar
            ) {
                MiBarSegmentedPicker(
                    options: ThermometerMenuBarFormat.allCases,
                    selection: Binding(
                        get: { preferences.thermometerFormat },
                        set: { newValue in
                            preferencesStore.update { $0.thermometerFormat = newValue }
                        }
                    ),
                    isEnabled: thermometerStore.configuration.showInMenuBar,
                    title: { $0.title }
                )
            }

            settingFootnote(String(localized: "示例：\(sampleSummary)"))

            SettingsDivider()

            settingRow(
                title: String(localized: "在菜单栏显示剩余分钟"),
                subtitle: String(localized: "延时关灯开启时在图标旁显示剩余时间"),
                controlAlignment: .trailing
            ) {
                Toggle(isOn: Binding(
                    get: { preferences.showDelayCountdown },
                    set: { newValue in
                        preferencesStore.update { $0.showDelayCountdown = newValue }
                    }
                )) {
                    EmptyView()
                }
                .labelsHidden()
                .accessibilityLabel(String(localized: "在菜单栏显示剩余分钟"))
                .toggleStyle(.switch)
                .controlSize(.small)
            }

            settingFootnote(String(localized: "延时剩余超过 1 分钟时，会在结束前 1 分钟发送本地通知提醒；取消延时或提前关灯会自动撤销。"))

            SettingsDivider()

            settingRow(
                title: String(localized: "点击图标直接开关台灯"),
                subtitle: String(localized: "左键单击开关当前台灯；右键或按住 ⌥ 左键打开面板"),
                controlAlignment: .trailing
            ) {
                Toggle(isOn: Binding(
                    get: { preferences.clickToTogglePower },
                    set: { newValue in
                        preferencesStore.update { $0.clickToTogglePower = newValue }
                    }
                )) {
                    EmptyView()
                }
                .labelsHidden()
                .accessibilityLabel(String(localized: "点击图标直接开关台灯"))
                .toggleStyle(.switch)
                .controlSize(.small)
            }

            settingFootnote(String(localized: "关闭后左键单击仍打开面板（原行为）；右键始终打开面板。"))
        }
    }

    // MARK: - 同步

    private var syncPreferencesSection: some View {
        sectionCard(title: String(localized: "同步"), icon: "arrow.triangle.2.circlepath", accent: MiBarDesign.Palette.info) {
            settingRow(
                title: String(localized: "自动同步间隔"),
                subtitle: String(localized: "让菜单栏图标与面板反映设备按键或米家 App 的改动")
            ) {
                MiBarSegmentedPicker(
                    options: BackgroundSyncInterval.allCases,
                    selection: Binding(
                        get: { appPreferences.backgroundSyncInterval },
                        set: { appPreferences.setBackgroundSyncInterval($0) }
                    ),
                    title: { $0.title }
                )
            }

            settingFootnote(String(localized: "连续失败时会自动退避到 15/30 秒；实时模式会增加局域网请求与功耗。"))

            SettingsDivider()

            settingRow(
                title: String(localized: "iCloud 偏好同步"),
                subtitle: syncStatusText,
                controlAlignment: .trailing
            ) {
                Toggle(isOn: Binding(
                    get: { syncStore.isEnabled && syncStore.isCloudAvailable },
                    set: { syncStore.setEnabled($0) }
                )) {
                    EmptyView()
                }
                .labelsHidden()
                .accessibilityLabel(String(localized: "iCloud 偏好同步"))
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
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .scaledFont(size: 13, weight: .medium)
                    .foregroundStyle(.primary)
                if let subtitle {
                    Text(subtitle)
                        .scaledFont(size: 12)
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
            .scaledFont(size: 11.5)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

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
}

/// 菜单栏图标样式选择器：直接展示 SF Symbols 图形；选中项用当前开灯配色显示 fill 变体，未选中为空心图标。
private struct MenuBarIconStylePicker: View {
    @Binding var selection: MenuBarIconStyle
    let activeColor: MenuBarActiveColor

    @Namespace private var thumbNamespace
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var trackColor: Color {
        colorScheme == .light ? Color.black.opacity(0.07) : Color.white.opacity(0.12)
    }

    private var thumbColor: Color {
        MiBarDesign.SettingsTheme.controlThumb(colorScheme)
    }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(MenuBarIconStyle.allCases) { style in
                let isSelected = selection == style
                Button {
                    guard !isSelected else { return }
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                        selection = style
                    }
                } label: {
                    icon(for: style, isSelected: isSelected)
                        .frame(maxWidth: .infinity)
                        .frame(height: 24)
                        .background {
                            if isSelected {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(thumbColor)
                                    .shadow(color: Color.black.opacity(0.25), radius: 1, y: 1)
                                    .matchedGeometryEffect(id: "thumb", in: thumbNamespace)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(style.title)
                .accessibilityLabel(style.title)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(2)
        .background {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(trackColor)
        }
    }

    @ViewBuilder
    private func icon(for style: MenuBarIconStyle, isSelected: Bool) -> some View {
        let symbol = Image(systemName: isSelected ? style.onSymbolName : style.offSymbolName)
            .font(.system(size: style.symbolPointSize, weight: .regular))
        if isSelected {
            if style == .circleBulb {
                // 与菜单栏一致：内灯泡实色 + 外圈约 45% 透明度的同色光晕，而不是实心黑/白圆盘。
                symbol
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(activeColor.swatchColor, activeColor.swatchColor.opacity(0.45))
            } else {
                symbol
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(activeColor.swatchColor, Color.primary)
            }
        } else {
            symbol
                .foregroundStyle(Color.secondary)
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
        case .coral: return Color(red: 1.0, green: 0.45, blue: 0.40)
        case .purple: return Color(red: 0.72, green: 0.50, blue: 1.0)
        case .pink: return Color(red: 1.0, green: 0.50, blue: 0.74)
        }
    }
}
