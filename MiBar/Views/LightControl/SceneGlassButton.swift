import SwiftUI

// MARK: - Mode Presentation

extension LightModeOption {
    /// 官方模式对应的 SF Symbol 图标。
    var icon: String {
        switch title {
        case String(localized: "阅读"):
            return "book.fill"
        case String(localized: "电脑"):
            return "laptopcomputer"
        case String(localized: "温馨"):
            return "heart.fill"
        case String(localized: "休闲"):
            return "cup.and.saucer.fill"
        case String(localized: "办公"):
            return "briefcase.fill"
        case String(localized: "娱乐"):
            return "gamecontroller.fill"
        default:
            return "slider.horizontal.3"
        }
    }

    /// 官方模式对应的磁贴强调色。
    var accentColor: Color {
        switch title {
        case String(localized: "阅读"):
            return .yellow
        case String(localized: "电脑"):
            return .cyan
        case String(localized: "温馨"):
            return .orange
        case String(localized: "休闲"):
            return .indigo
        case String(localized: "办公"):
            return .green
        case String(localized: "娱乐"):
            return .purple
        default:
            return .gray
        }
    }
}

// MARK: - Scene Glass Button (HomeView Squircle Tile)

/// 参考 Apple HomeView 底部方格磁贴设计的毛玻璃卡片
struct SceneGlassButton: View {
    let title: String
    let icon: String
    let accentColor: Color
    let isSelected: Bool
    let isEnabled: Bool
    var shortcutHint: String? = nil
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                ZStack {
                    Circle()
                        .fill(
                            isSelected
                                ? accentColor
                                : (isHovered ? accentColor.opacity(0.20) : Color.primary.opacity(0.08))
                        )
                        .frame(width: 28, height: 28)
                        .shadow(
                            color: isSelected ? accentColor.opacity(0.4) : .clear,
                            radius: 6,
                            y: 2
                        )

                    Image(systemName: icon)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(
                            isSelected
                                ? Color.white
                                : (isHovered ? accentColor : .secondary)
                        )
                }

                Text(title)
                    .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .foregroundStyle(
                        isSelected || isHovered ? Color.primary : Color.primary.opacity(0.85)
                    )
            }
            .padding(.vertical, 9)
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity)
            .background {
                // 毛玻璃底层材质与色彩浸润
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay {
                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                            .fill(
                                isSelected
                                    ? LinearGradient(
                                        colors: [
                                            accentColor.opacity(0.24),
                                            accentColor.opacity(0.10)
                                        ],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                    : LinearGradient(
                                        colors: [
                                            Color.primary.opacity(isHovered ? 0.08 : 0.04),
                                            Color.primary.opacity(isHovered ? 0.04 : 0.02)
                                        ],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                            )
                    }
                    .overlay {
                        // 顶部液态玻璃高光反光 (Specular highlight)
                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(isSelected ? 0.28 : (isHovered ? 0.22 : 0.14)),
                                        Color.clear
                                    ],
                                    startPoint: .top,
                                    endPoint: .center
                                )
                            )
                    }
            }
            .overlay {
                // 玻璃高光反光描边
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: isSelected
                                ? [
                                    accentColor.opacity(0.65),
                                    accentColor.opacity(0.22)
                                ]
                                : [
                                    Color.primary.opacity(isHovered ? 0.22 : 0.12),
                                    Color.primary.opacity(isHovered ? 0.09 : 0.04)
                                ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: isSelected ? 1.0 : 0.85
                    )
            }
            .contentShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
            .scaleEffect(isHovered && isEnabled ? 1.02 : 1.0)
            .animation(.spring(response: 0.22, dampingFraction: 0.8), value: isHovered)
            .animation(.spring(response: 0.25, dampingFraction: 0.78), value: isSelected)
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .onHover { hovering in
            isHovered = isEnabled && hovering
        }
        .help(shortcutHint.map { String(localized: "\(title)（快捷键 \($0)）") } ?? title)
    }
}

// MARK: - Light Menu Modes Section

/// HomeView 风格四列官方灯光模式方格磁贴区块
struct LightMenuModesSection: View {
    let store: LightStore

    private let columns = [
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8),
    ]

    var body: some View {
        let modes = store.profile.modes
        if !modes.isEmpty {
            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(Array(modes.enumerated()), id: \.element.id) { index, mode in
                    let isSelected = store.state.isOn && store.state.mode == mode.id

                    SceneGlassButton(
                        title: mode.title,
                        icon: mode.icon,
                        accentColor: mode.accentColor,
                        isSelected: isSelected,
                        isEnabled: store.isConfigured,
                        shortcutHint: index < 9 ? "\(index + 1)" : nil
                    ) {
                        store.selectMode(mode.id)
                    }
                }
            }
            .opacity(store.isConfigured ? (store.state.isOn ? 1 : 0.88) : 0.5)
        }
    }
}
