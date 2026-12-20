import AppKit
import SwiftUI

/// HomeView 风格紧凑底部工具栏（设备设置、刷新、关于、退出）
struct LightMenuFooterView: View {
    @Bindable var store: LightStore
    let onOpenSettings: () -> Void
    @Binding var isShowingAbout: Bool

    var body: some View {
        HStack(spacing: 6) {
            UtilityPillButton(
                title: String(localized: "设置"),
                icon: "gearshape",
                helpText: String(localized: "打开设置窗口 (⌘,)")
            ) {
                onOpenSettings()
            }
            .keyboardShortcut(",", modifiers: .command)

            UtilityPillButton(
                title: String(localized: "刷新"),
                icon: "arrow.clockwise",
                helpText: String(localized: "刷新台灯状态 (⌘R)")
            ) {
                Task {
                    await store.refresh()
                }
            }
            .keyboardShortcut("r", modifiers: .command)

            UtilityPillButton(
                title: String(localized: "关于"),
                icon: "info.circle",
                helpText: String(localized: "关于 MiBar")
            ) {
                isShowingAbout = true
            }

            UtilityPillButton(
                title: String(localized: "退出"),
                icon: "power",
                isDestructive: true,
                helpText: String(localized: "退出 MiBar (⌘Q)")
            ) {
                NSApp.terminate(nil)
            }
            .keyboardShortcut("q", modifiers: .command)
        }
    }
}

private struct UtilityPillButton: View {
    let title: String
    let icon: String
    var isDestructive: Bool = false
    let helpText: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10.5, weight: .medium))
                Text(title)
                    .font(.system(size: 10.5, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(
                isDestructive
                    ? (isHovered ? Color.red : Color.secondary)
                    : (isHovered ? Color.primary : Color.secondary)
            )
            .frame(maxWidth: .infinity)
            .frame(height: 30)
            .background {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(
                                isDestructive && isHovered
                                    ? Color.red.opacity(0.12)
                                    : Color.primary.opacity(isHovered ? 0.08 : 0.035)
                            )
                    }
            }
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        isDestructive && isHovered
                            ? Color.red.opacity(0.24)
                            : Color.primary.opacity(isHovered ? 0.16 : 0.08),
                        lineWidth: 0.75
                    )
            }
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
        .help(helpText)
    }
}
