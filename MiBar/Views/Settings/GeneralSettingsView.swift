import SwiftUI

/// 通用设置：语言切换与外观设置。
struct GeneralSettingsView: View {
    @State private var preferences = AppPreferencesStore.shared

    var body: some View {
        SettingsPageContainer {
            SettingsPageHeader(
                title: String(localized: "通用"),
                subtitle: String(localized: "语言、外观与应用信息")
            )

            SettingsCard(title: String(localized: "语言"), icon: "globe", accent: MiBarDesign.Palette.info) {
                settingRow(
                    title: String(localized: "界面语言"),
                    description: String(localized: "应用与小组件文案会按系统语言显示；手动切换后需重启应用生效。")
                ) {
                    Picker(String(localized: "界面语言"), selection: Binding(
                        get: { preferences.language },
                        set: { preferences.setLanguage($0) }
                    )) {
                        ForEach(AppLanguage.allCases) { language in
                            Text(language.title).tag(language)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .controlSize(.small)
                    .frame(width: 230)
                }

                if preferences.language != .system {
                    HStack(spacing: 10) {
                        Image(systemName: "info.circle")
                            .font(.system(size: 12))
                            .foregroundStyle(.orange)
                        Text(String(localized: "已保存语言偏好，重启 MiBar 后界面文案将切换到所选语言。"))
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        Button(String(localized: "立即重启")) {
                            preferences.relaunch()
                        }
                        .buttonStyle(MiBarSecondaryButtonStyle())
                        .controlSize(.small)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(Color.orange.opacity(0.08))
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(Color.orange.opacity(0.18), lineWidth: 0.8)
                    }
                }
            }

            SettingsCard(title: String(localized: "外观"), icon: "circle.lefthalf.filled", accent: MiBarDesign.Palette.preference) {
                settingRow(
                    title: String(localized: "应用外观"),
                    description: String(localized: "覆盖系统深浅色设置，立即作用于菜单栏面板与设置窗口。")
                ) {
                    Picker(String(localized: "应用外观"), selection: Binding(
                        get: { preferences.appearance },
                        set: { preferences.setAppearance($0) }
                    )) {
                        ForEach(AppAppearance.allCases) { appearance in
                            Text(appearance.title).tag(appearance)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .controlSize(.small)
                    .frame(width: 230)
                }
            }

            SettingsCard(title: String(localized: "隐私与安全"), icon: "lock.shield", accent: MiBarDesign.Palette.success) {
                VStack(alignment: .leading, spacing: 8) {
                    privacyLine(String(localized: "台灯控制仅通过局域网 miIO 直连，不经过云端。"))
                    privacyLine(String(localized: "设备 Token 仅保存在 macOS 钥匙串，不参与 iCloud 偏好同步、不写入日志与诊断报告。"))
                    privacyLine(String(localized: "偏好同步只包含菜单栏显示偏好与全局快捷键。"))
                }
            }
        }
    }

    private func settingRow<Control: View>(
        title: String,
        description: String,
        @ViewBuilder control: () -> Control
    ) -> some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                Text(description)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            control()
        }
    }

    private func privacyLine(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Circle()
                .fill(Color.secondary.opacity(0.5))
                .frame(width: 4, height: 4)
                .padding(.top, 6)
            Text(text)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// 全局快捷键设置。
struct HotkeySettingsView: View {
    var body: some View {
        SettingsPageContainer {
            SettingsPageHeader(
                title: String(localized: "快捷键"),
                subtitle: String(localized: "全局快捷键与面板内快捷键")
            )

            SettingsCard(title: String(localized: "全局快捷键"), icon: "keyboard", accent: MiBarDesign.Palette.preference) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(String(localized: "切换当前台灯开关"))
                            .font(.system(size: 13, weight: .medium))
                        Text(String(localized: "在任意应用中按下即可切换当前台灯；默认 ⌥⌘L，支持 F1–F20，Esc 取消录制。"))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 12)
                    HotKeyRecorderButton(center: .shared)
                }
            }

            SettingsCard(title: String(localized: "面板内快捷键"), icon: "command", accent: .secondary) {
                VStack(alignment: .leading, spacing: 6) {
                    shortcutLine("Space", String(localized: "开关当前台灯"))
                    shortcutLine("↑ / ↓", String(localized: "亮度每次 +5% / -5%"))
                    shortcutLine("← / →", String(localized: "色温每次 -250K / +250K"))
                    shortcutLine("1–9", String(localized: "切换官方灯光模式"))
                    shortcutLine("⌘R", String(localized: "刷新当前台灯状态"))
                    shortcutLine("⌘,", String(localized: "打开设置窗口"))
                    shortcutLine("⌘Q", String(localized: "退出 MiBar"))
                }
            }
        }
    }

    private func shortcutLine(_ key: String, _ description: String) -> some View {
        HStack(spacing: 12) {
            Text(key)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.07)))
                .frame(minWidth: 68, alignment: .center)
            Text(description)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .frame(minHeight: 26)
    }
}

/// 诊断与统计设置页。
struct DiagnosticsSettingsView: View {
    @Bindable var manager: LampManager
    @State private var selectedSection = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SettingsPageHeader(
                title: String(localized: "诊断与统计"),
                subtitle: String(localized: "miIO 请求记录、诊断信息与使用统计")
            ) {
                Picker("", selection: $selectedSection) {
                    Text(String(localized: "诊断信息")).tag(0)
                    Text(String(localized: "使用统计")).tag(1)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .controlSize(.small)
                .frame(width: 200)
            }
            .padding(.horizontal, SettingsMetrics.pagePadding)
            .padding(.top, SettingsMetrics.pagePadding)

            if selectedSection == 0 {
                if let store = manager.selectedLamp {
                    DiagnosticsView(store: store, onBack: {}, showsBackButton: false)
                        .padding(.horizontal, SettingsMetrics.pagePadding)
                        .padding(.bottom, 20)
                } else {
                    Text(String(localized: "请先在「台灯与分组」中添加台灯。"))
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                        .padding(SettingsMetrics.pagePadding)
                    Spacer()
                }
            } else {
                UsageStatisticsView(onBack: {}, showsBackButton: false)
                    .padding(.horizontal, SettingsMetrics.pagePadding)
                    .padding(.bottom, 20)
            }
        }
    }
}

/// 关于设置页：版本信息、更新检查与链接。
struct AboutSettingsView: View {
    @State private var updateStore = UpdateStore.shared

    private var appVersion: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "v\(version) (\(build))"
    }

    var body: some View {
        SettingsPageContainer {
            SettingsPageHeader(title: String(localized: "关于"), subtitle: String(localized: "MiBar 版本与项目链接"))

            SettingsCard(title: String(localized: "MiBar"), icon: "info.circle", accent: MiBarDesign.Palette.info) {
                HStack(spacing: 16) {
                    if let appIcon = NSImage(named: "AppIcon") ?? NSApp.applicationIconImage {
                        Image(nsImage: appIcon)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 64, height: 64)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("MiBar")
                            .font(.system(size: 18, weight: .bold))
                        Text(appVersion)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        Text(String(localized: "专为 macOS 设计的米家桌面设备菜单栏工具"))
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }

                Divider().opacity(0.3)

                HStack(spacing: 12) {
                    Button {
                        Task { await updateStore.checkForUpdates() }
                    } label: {
                        HStack(spacing: 5) {
                            if updateStore.state == .checking {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "arrow.triangle.2.circlepath")
                                    .font(.system(size: 10.5, weight: .semibold))
                            }
                            Text(updateStore.state == .checking ? String(localized: "正在检查更新…") : String(localized: "检查更新"))
                                .font(.system(size: 11.5, weight: .medium))
                        }
                    }
                    .buttonStyle(MiBarSecondaryButtonStyle())
                    .controlSize(.small)
                    .disabled(updateStore.state == .checking)

                    updateStatusText
                    Spacer(minLength: 0)
                }
            }

            SettingsCard(title: String(localized: "链接"), icon: "link", accent: MiBarDesign.Palette.info) {
                HStack(spacing: 20) {
                    linkButton(String(localized: "官方网站"), icon: "safari", url: "https://mibar.pages.dev/")
                    linkButton(String(localized: "GitHub 仓库"), icon: "link", url: "https://github.com/extrastu/MiBar")
                    linkButton(String(localized: "需求与路线图"), icon: "map", url: "https://github.com/extrastu/MiBar/blob/main/docs/REQUIREMENTS.md")
                    Spacer(minLength: 0)
                }
                Text("MIT License · Copyright © 2026 extrastu")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
            }
        }
    }

    @ViewBuilder
    private var updateStatusText: some View {
        switch updateStore.state {
        case .idle, .checking:
            EmptyView()
        case .finished(let result):
            switch result {
            case .upToDate:
                Text(String(localized: "已是最新版本"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            case .updateAvailable(_, let latest, let releaseURL, _):
                HStack(spacing: 6) {
                    Text(String(localized: "发现新版本 v\(latest.description)"))
                        .font(.system(size: 11.5, weight: .medium))
                    Button(String(localized: "前往下载")) {
                        NSWorkspace.shared.open(releaseURL)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                }
            case .invalidVersion(let raw):
                Text(String(localized: "版本号格式无效：\(raw)"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            case .failed(let message):
                Text(message)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func linkButton(_ title: String, icon: String, url: String) -> some View {
        Button {
            if let url = URL(string: url) {
                NSWorkspace.shared.open(url)
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 11.5, weight: .medium))
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 8.5, weight: .semibold))
            }
            .foregroundStyle(Color.accentColor)
        }
        .buttonStyle(.plain)
    }
}
