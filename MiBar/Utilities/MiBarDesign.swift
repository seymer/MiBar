import AppKit
import SwiftUI

/// 全局视觉设计令牌：统一强调色与圆角层级。
enum MiBarDesign {
    enum Palette {
        static let lamp = Color.orange
        static let lampCool = Color(red: 0.42, green: 0.74, blue: 1.0)
        static let thermometer = Color.cyan
        static let success = Color.green
        static let warning = Color.orange
        static let danger = Color.red
        static let info = Color.blue
        static let preference = Color.purple
    }

    enum Radius {
        static let small: CGFloat = 7
        static let medium: CGFloat = 10
        static let large: CGFloat = 12
        static let hero: CGFloat = 16
    }

    /// 设置窗口设计令牌：对齐 macOS 26 系统设置的中性 Liquid Glass 配色。
    enum SettingsTheme {
        static func color(_ hex: UInt32, alpha: Double = 1) -> Color {
            Color(
                .sRGB,
                red: Double((hex >> 16) & 0xFF) / 255,
                green: Double((hex >> 8) & 0xFF) / 255,
                blue: Double(hex & 0xFF) / 255,
                opacity: alpha
            )
        }

        static func accent(_ scheme: ColorScheme) -> Color {
            scheme == .light ? color(0x0A82FF) : color(0x0A84FF)
        }

        static func windowBackground(_ scheme: ColorScheme) -> Color {
            Color(nsColor: .windowBackgroundColor)
        }

        static func sidebarFill(_ scheme: ColorScheme) -> Color {
            scheme == .light ? color(0xE8E8ED, alpha: 0.55) : color(0x2A2A2D, alpha: 0.55)
        }

        static func mainFill(_ scheme: ColorScheme) -> Color {
            Color(nsColor: .windowBackgroundColor)
        }

        static func cardFill(_ scheme: ColorScheme) -> Color {
            scheme == .light
                ? Color(nsColor: .controlBackgroundColor).opacity(0.92)
                : color(0x2C2C2E, alpha: 0.92)
        }

        static func border(_ scheme: ColorScheme) -> Color {
            scheme == .light ? Color.black.opacity(0.08) : Color.white.opacity(0.08)
        }

        static func separator(_ scheme: ColorScheme) -> Color {
            Color(nsColor: .separatorColor)
        }

        /// 原生分段控件 / 切换条的选中滑块颜色。
        static func controlThumb(_ scheme: ColorScheme) -> Color {
            scheme == .light ? Color.white : color(0x65656B)
        }
    }
}

/// 设置窗口使用：让紧凑字号跟随系统文字大小，菜单栏与 widget 仍保留固定紧凑排版。
private struct ScaledFontModifier: ViewModifier {
    @ScaledMetric(relativeTo: .body) private var size: CGFloat = 0
    let weight: Font.Weight
    let design: Font.Design?

    init(size: CGFloat, weight: Font.Weight = .regular, design: Font.Design? = nil) {
        self._size = ScaledMetric(wrappedValue: size, relativeTo: .body)
        self.weight = weight
        self.design = design
    }

    func body(content: Content) -> some View {
        content.font(.system(size: size, weight: weight, design: design ?? .default))
    }
}

extension View {
    func scaledFont(
        size: CGFloat,
        weight: Font.Weight = .regular,
        design: Font.Design? = nil
    ) -> some View {
        modifier(ScaledFontModifier(size: size, weight: weight, design: design))
    }
}

/// 复制操作成功后的短暂无干扰反馈胶囊。
struct CopyStatusPill: View {
    let text: String?

    var body: some View {
        Group {
            if let text {
                HStack(spacing: 5) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 11, weight: .semibold))
                    Text(text)
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(Capsule(style: .continuous).fill(MiBarDesign.Palette.success))
                .shadow(color: MiBarDesign.Palette.success.opacity(0.22), radius: 6, y: 2)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .animation(.easeOut(duration: 0.18), value: text)
        .accessibilityAddTraits(.isSummaryElement)
    }
}

/// 设置页分组底层材质：中性半透明卡片 + 0.5pt 细边框，对齐 macOS 26 系统设置的分组列表。
struct SettingsCardBackground: View {
    var cornerRadius: CGFloat = 10

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        shape
            .fill(MiBarDesign.SettingsTheme.cardFill(colorScheme))
            .overlay {
                shape.strokeBorder(MiBarDesign.SettingsTheme.border(colorScheme), lineWidth: 0.5)
            }
    }
}

/// 菜单栏弹窗统一卡片底：中性毛玻璃 + 细描边，对齐 macOS 27 系统面板。
struct PanelCardBackground: View {
    var cornerRadius: CGFloat = 16
    var isHovered: Bool = false

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        shape
            .fill(.ultraThinMaterial)
            .overlay {
                shape.fill(MiBarDesign.SettingsTheme.cardFill(colorScheme).opacity(isHovered ? 0.75 : 0.55))
            }
            .overlay {
                shape.strokeBorder(
                    isHovered ? Color.primary.opacity(0.16) : MiBarDesign.SettingsTheme.border(colorScheme),
                    lineWidth: 0.75
                )
            }
    }
}

/// 设置卡片内相邻行之间的系统分割线。
struct SettingsDivider: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Rectangle()
            .fill(MiBarDesign.SettingsTheme.separator(colorScheme))
            .frame(height: 0.5)
            .padding(.vertical, -2)
    }
}

/// macOS 经典分段控件：浅灰轨道 + 白色滑块 + 轻阴影，替代当前系统的灰色选中块。
struct MiBarSegmentedPicker<Option: Hashable>: View {
    let options: [Option]
    @Binding var selection: Option
    var isEnabled: Bool = true
    let title: (Option) -> String

    @Namespace private var thumbNamespace
    @Environment(\.colorScheme) private var colorScheme

    private var trackColor: Color {
        colorScheme == .light ? Color.black.opacity(0.07) : Color.white.opacity(0.12)
    }

    private var thumbColor: Color {
        MiBarDesign.SettingsTheme.controlThumb(colorScheme)
    }

    private var thumbShadow: Color {
        Color.black.opacity(0.25)
    }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                let isSelected = selection == option
                Button {
                    guard isEnabled, !isSelected else { return }
                    withAnimation(.easeOut(duration: 0.16)) {
                        selection = option
                    }
                } label: {
                    Text(title(option))
                        .scaledFont(size: 11.5, weight: isSelected ? .semibold : .regular)
                        .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .frame(maxWidth: .infinity)
                        .frame(height: 24)
                        .background {
                            if isSelected {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(thumbColor)
                                    .shadow(color: thumbShadow, radius: 1, y: 1)
                                    .matchedGeometryEffect(id: "thumb", in: thumbNamespace)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!isEnabled)
                .accessibilityLabel(title(option))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(2)
        .background {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(trackColor)
        }
        .opacity(isEnabled ? 1 : 0.55)
    }
}
