import AppKit
import SwiftUI

/// 设置窗口统一的间距与尺寸规范。
enum SettingsMetrics {
    static let pagePadding: CGFloat = 24
    static let sectionSpacing: CGFloat = 18
    static let cardPadding: CGFloat = 16
    static let cardSpacing: CGFloat = 12
    static let rowSpacing: CGFloat = 10
    static let maxContentWidth: CGFloat = 680
}

/// 设置窗口根视图：左侧分页侧边栏 + 右侧内容区。
struct SettingsRootView: View {
    @Bindable var manager: LampManager
    @Bindable var thermometerStore: ThermometerStore
    @State private var router = SettingsRouter.shared

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 200)
            Divider()
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(minWidth: 780, minHeight: 540)
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay(alignment: .bottom) {
            if let activity = bottomActivityText {
                HStack(spacing: 9) {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.85)
                    Text(activity)
                        .font(.system(size: 11.5, weight: .medium))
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
        .animation(.easeOut(duration: 0.18), value: bottomActivityText)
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
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Image(systemName: "lightbulb.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.orange)
                Text("MiBar")
                    .font(.system(size: 14, weight: .semibold))
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.top, 16)
            .padding(.bottom, 12)

            ForEach(Array(SettingsTab.allCases.enumerated()), id: \.element.id) { index, tab in
                if index == 2 || index == 5 {
                    Divider()
                        .padding(.horizontal, 14)
                        .padding(.vertical, 4)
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
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 16)
                .padding(.bottom, 14)
        }
        .background(Color.primary.opacity(0.025))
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
            AboutSettingsView()
        }
    }
}

/// 侧边栏分页按钮（带悬停反馈）。
private struct SettingsSidebarItem: View {
    let tab: SettingsTab
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                if isSelected {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(Color.accentColor)
                        .frame(width: 3, height: 16)
                        .padding(.leading, -6)
                        .padding(.trailing, -3)
                }
                Image(systemName: tab.icon)
                    .font(.system(size: 12.5, weight: .medium))
                    .frame(width: 18)
                    .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                Text(tab.title)
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(.primary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 9)
            .frame(height: 32)
            .background {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        isSelected
                            ? Color.accentColor.opacity(0.14)
                            : (isHovered ? Color.primary.opacity(0.055) : Color.clear)
                    )
            }
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.1)) {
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
            .padding(SettingsMetrics.pagePadding)
        }
    }
}

/// 设置页通用卡片容器。
struct SettingsCard<Content: View>: View {
    let title: String
    let icon: String
    var accent: Color = Color.accentColor
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsMetrics.cardSpacing) {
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
            content
        }
        .padding(SettingsMetrics.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            SettingsCardBackground(tint: accent)
        }
        .overlay {
            RoundedRectangle(cornerRadius: MiBarDesign.Radius.large, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [accent.opacity(0.16), Color.primary.opacity(0.06)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.8
                )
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
                            .font(.system(size: 11, weight: .semibold))
                        Text(String(localized: "返回"))
                            .font(.system(size: 12, weight: .medium))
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

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.primary)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 11.5))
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
