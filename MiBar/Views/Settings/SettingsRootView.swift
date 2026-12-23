import AppKit
import Combine
import SwiftUI

/// 设置窗口统一的间距与尺寸规范。
enum SettingsMetrics {
    static let pagePadding: CGFloat = 24
    static let sectionSpacing: CGFloat = 18
    static let cardPadding: CGFloat = 14
    static let cardSpacing: CGFloat = 10
    static let rowSpacing: CGFloat = 10
    static let maxContentWidth: CGFloat = 760
}

/// 设置窗口根视图：左侧半透明侧边栏 + 右侧中性内容区，对齐 macOS 26 系统设置配色。
struct SettingsRootView: View {
    @Bindable var manager: LampManager
    @Bindable var thermometerStore: ThermometerStore
    @State private var router = SettingsRouter.shared
    @State private var storageWarning: LocalConfigStore.StorageWarning?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            MiBarDesign.SettingsTheme.windowBackground(colorScheme)

            HStack(spacing: 0) {
                sidebar
                    .frame(width: 210)

                detail
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .background {
                        Rectangle().fill(MiBarDesign.SettingsTheme.mainFill(colorScheme))
                    }
            }
        }
        .frame(minWidth: 820, minHeight: 600)
        .ignoresSafeArea(.container, edges: .top)
        .overlay(alignment: .bottom) {
            if let activity = bottomActivityText {
                HStack(spacing: 9) {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.85)
                    Text(activity)
                        .scaledFont(size: 11.5, weight: .medium)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background {
                    Capsule(style: .continuous)
                        .fill(.ultraThinMaterial)
                        .overlay {
                            Capsule(style: .continuous)
                                .fill(MiBarDesign.Palette.info.opacity(0.07))
                        }
                }
                .overlay {
                    Capsule(style: .continuous)
                        .strokeBorder(MiBarDesign.Palette.info.opacity(0.20), lineWidth: 0.8)
                }
                .shadow(color: Color.black.opacity(0.10), radius: 8, y: 3)
                .padding(.bottom, 14)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .accessibilityAddTraits(.isSummaryElement)
            }
        }
        .overlay(alignment: .top) {
            if let storageWarning {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .scaledFont(size: 12)
                        .foregroundStyle(.orange)
                    Text(storageWarning.message)
                        .scaledFont(size: 11.5, weight: .medium)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Button {
                        LocalConfigStore.clearStorageWarning()
                        self.storageWarning = nil
                    } label: {
                        Image(systemName: "xmark")
                            .scaledFont(size: 10, weight: .semibold)
                            .foregroundStyle(.secondary)
                            .frame(width: 20, height: 20)
                    }
                    .buttonStyle(.plain)
                    .help(String(localized: "关闭"))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .frame(maxWidth: 600)
                .background {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(.ultraThinMaterial)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.orange.opacity(0.35), lineWidth: 0.8)
                }
                .padding(.top, 10)
                .padding(.horizontal, 16)
            }
        }
        .onAppear {
            storageWarning = LocalConfigStore.currentStorageWarning()
        }
        .onReceive(NotificationCenter.default.publisher(for: LocalConfigStore.storageWarningDidChange)) { _ in
            storageWarning = LocalConfigStore.currentStorageWarning()
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: bottomActivityText)
    }

    /// 设置窗口底部临时任务文案：分组命令 > 云扫码 > IP 自动发现。
    private var bottomActivityText: String? {
        if let activity = manager.groupCommandActivity {
            return String(localized: "分组命令：\(activity.groupName) · \(activity.completed)/\(activity.total) 盏")
        }
        if manager.cloudImport.isCloudLoginActive {
            let status = manager.cloudImport.cloudLoginStatus
            return status.isEmpty ? String(localized: "正在连接米家云服务…") : status
        }
        if let lamp = manager.selectedLamp, lamp.isDiscovering {
            return String(localized: "正在查找 \(lamp.displayName) 的 IP…")
        }
        if manager.lamps.contains(where: { $0.isDiscovering }) {
            return String(localized: "正在查找设备 IP…")
        }
        return nil
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            // 为窗口信号灯留出顶部空间；原来的灯泡 + MiBar 品牌行已移除。
            Spacer(minLength: 0)
                .frame(height: 60)

            ForEach(Array(SettingsTab.allCases.enumerated()), id: \.element.id) { index, tab in
                if index == 2 || index == 5 {
                    Rectangle()
                        .fill(MiBarDesign.SettingsTheme.border(colorScheme))
                        .frame(height: 0.5)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                }
                SettingsSidebarItem(
                    tab: tab,
                    isSelected: router.selectedTab == tab
                ) {
                    router.selectedTab = tab
                }
                .padding(.horizontal, 10)
            }

            Spacer()

            Text(String(localized: "版本 \(appVersion)"))
                .scaledFont(size: 12)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.bottom, 14)
        }
        .background {
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                Rectangle().fill(MiBarDesign.SettingsTheme.sidebarFill(colorScheme))
            }
        }
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(MiBarDesign.SettingsTheme.border(colorScheme))
                .frame(width: 0.5)
        }
    }

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
    }

    @ViewBuilder
    private var detail: some View {
        switch router.selectedTab {
        case .general:
            GeneralSettingsView()
        case .appearance:
            SettingsPageContainer {
                SettingsPageHeader(
                    title: String(localized: "菜单栏与外观"),
                    subtitle: String(localized: "菜单栏图标、摘要显示与同步偏好")
                )
                MenuBarPreferencesView(
                    thermometerStore: thermometerStore,
                    preferencesStore: .shared,
                    onBack: {},
                    showsBackButton: false
                )
            }
        case .lamps:
            LampsSettingsView(manager: manager, thermometerStore: thermometerStore)
        case .thermometers:
            ThermometersSettingsView(manager: manager, thermometerStore: thermometerStore)
        case .hotkey:
            HotkeySettingsView()
        case .diagnostics:
            DiagnosticsSettingsView(manager: manager)
        case .about:
            AboutSettingsView(manager: manager)
        }
    }
}

/// 侧边栏分页按钮：系统 SF Symbol 图标 + 实心蓝色胶囊选中态。
private struct SettingsSidebarItem: View {
    let tab: SettingsTab
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovered = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: tab.icon)
                    .scaledFont(size: 13, weight: .medium)
                    .frame(width: 18)
                    .foregroundStyle(isSelected ? Color.white : Color.secondary)

                Text(tab.title)
                    .scaledFont(size: 13, weight: isSelected ? .semibold : .regular)
                    .foregroundStyle(isSelected ? Color.white : Color.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(
                        isSelected
                            ? MiBarDesign.SettingsTheme.accent(colorScheme)
                            : (isHovered ? Color.primary.opacity(0.055) : Color.clear)
                    )
            }
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.1)) {
                isHovered = hovering
            }
        }
    }
}

/// 设置页统一滚动容器：统一页边距与最大内容宽度。
struct SettingsPageContainer<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: SettingsMetrics.sectionSpacing) {
                content
            }
            .frame(maxWidth: SettingsMetrics.maxContentWidth, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 32)
            .padding(.top, 24)
            .padding(.bottom, 32)
        }
    }
}

/// 设置页通用分组容器：分组标题在卡片外，卡片本体是中性半透明列表。
struct SettingsCard<Content: View>: View {
    let title: String
    let icon: String
    var accent: Color = Color.accentColor
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .scaledFont(size: 12, weight: .semibold)
                .foregroundStyle(.secondary)
                .padding(.leading, 4)

            VStack(alignment: .leading, spacing: SettingsMetrics.cardSpacing) {
                content
            }
            .padding(.horizontal, SettingsMetrics.cardPadding)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                SettingsCardBackground()
            }
        }
    }
}

/// 设置页顶部标题行（含可选返回按钮与右侧操作）。
struct SettingsPageHeader<Actions: View>: View {
    let title: String
    var subtitle: String? = nil
    var onBack: (() -> Void)? = nil
    @ViewBuilder var actions: Actions

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            if let onBack {
                Button {
                    onBack()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "chevron.left")
                            .scaledFont(size: 11, weight: .semibold)
                        Text(String(localized: "返回"))
                            .scaledFont(size: 12, weight: .medium)
                    }
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 9)
                    .frame(height: 30)
                    .background {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.primary.opacity(0.05))
                    }
                }
                .buttonStyle(.plain)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .scaledFont(size: 22, weight: .bold)
                    .foregroundStyle(.primary)
                if let subtitle {
                    Text(subtitle)
                        .scaledFont(size: 13)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: 12)
            actions
        }
        .padding(.bottom, 2)
    }
}

extension SettingsPageHeader where Actions == EmptyView {
    init(title: String, subtitle: String? = nil, onBack: (() -> Void)? = nil) {
        self.title = title
        self.subtitle = subtitle
        self.onBack = onBack
        self.actions = EmptyView()
    }
}
