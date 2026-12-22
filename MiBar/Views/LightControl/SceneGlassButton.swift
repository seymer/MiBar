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

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                ZStack {
                    Circle()
                        .fill(
                            isSelected
                                ? Color.accentColor
                                : (isHovered ? accentColor.opacity(0.18) : Color.primary.opacity(0.07))
                        )
                        .frame(width: 28, height: 28)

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
                PanelCardBackground(cornerRadius: 15, isHovered: isHovered)
            }
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .fill(Color.accentColor.opacity(0.10))
                        .overlay {
                            RoundedRectangle(cornerRadius: 15, style: .continuous)
                                .strokeBorder(Color.accentColor.opacity(0.45), lineWidth: 0.9)
                        }
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
            .animation(reduceMotion ? .none : .easeOut(duration: 0.14), value: isHovered)
            .animation(reduceMotion ? .none : .easeOut(duration: 0.18), value: isSelected)
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .accessibilityLabel(title)
        .accessibilityValue(isSelected ? String(localized: "已选中") : String(localized: "未选中"))
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .accessibilityHint(
            isSelected
                ? String(localized: "当前模式，点击以取消当前模式")
                : String(localized: "点击以应用此模式")
        )
        .onHover { hovering in
            isHovered = isEnabled && hovering
        }
        .help(shortcutHint.map { String(localized: "\(title)（快捷键 \($0)）") } ?? title)
    }
}

// MARK: - Light Menu Modes Section

/// 四列布局：前几行等宽铺满，最后一行不足四个时整体居中，保持所有磁贴同宽。
private struct CenteredLastRowLayout: Layout {
    let columns: Int
    let spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions().width
        let tileWidth = tileWidth(for: width)
        let rowHeight = subviews
            .map { $0.sizeThatFits(ProposedViewSize(width: tileWidth, height: nil)).height }
            .max() ?? 0
        let rows = subviews.isEmpty ? 0 : Int(ceil(Double(subviews.count) / Double(columns)))
        return CGSize(
            width: width,
            height: CGFloat(rows) * rowHeight + CGFloat(max(0, rows - 1)) * spacing
        )
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard !subviews.isEmpty else { return }
        let tileWidth = tileWidth(for: bounds.width)
        let rowHeight = subviews
            .map { $0.sizeThatFits(ProposedViewSize(width: tileWidth, height: nil)).height }
            .max() ?? 0

        for index in subviews.indices {
            let row = index / columns
            let column = index % columns
            let rowCount = min(columns, subviews.count - row * columns)
            let rowWidth = CGFloat(rowCount) * tileWidth + CGFloat(max(0, rowCount - 1)) * spacing
            let startX = bounds.minX + (bounds.width - rowWidth) / 2
            let x = startX + CGFloat(column) * (tileWidth + spacing)
            let y = bounds.minY + CGFloat(row) * (rowHeight + spacing)
            subviews[index].place(
                at: CGPoint(x: x, y: y),
                proposal: ProposedViewSize(width: tileWidth, height: rowHeight)
            )
        }
    }

    private func tileWidth(for containerWidth: CGFloat) -> CGFloat {
        max(0, (containerWidth - spacing * CGFloat(max(0, columns - 1))) / CGFloat(columns))
    }
}

/// HomeView 风格四列官方灯光模式方格磁贴区块
struct LightMenuModesSection: View {
    let store: LightStore

    var body: some View {
        let modes = store.profile.sceneOptions
        if !modes.isEmpty {
            CenteredLastRowLayout(columns: 4, spacing: 8) {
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
