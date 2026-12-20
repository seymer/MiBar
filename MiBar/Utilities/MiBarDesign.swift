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

/// 设置页卡片底层材质：淡色渐变 + 主题色浸润 + 顶部高光，与主面板玻璃卡片语言保持一致。
struct SettingsCardBackground: View {
    let tint: Color
    var cornerRadius: CGFloat = MiBarDesign.Radius.large

    @Environment(\.colorScheme) private var colorScheme

    private var isLight: Bool { colorScheme == .light }
    private var washAlpha: Double { isLight ? 0.09 : 0.035 }
    private var tintAlpha: Double { isLight ? 0.08 : 0.055 }
    private var topRimAlpha: Double { isLight ? 0.68 : 0.18 }
    private var bottomRimAlpha: Double { isLight ? 0.22 : 0.05 }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        ZStack {
            shape.fill(
                LinearGradient(
                    colors: [
                        Color.primary.opacity(isLight ? 0.055 : 0.075),
                        Color.primary.opacity(isLight ? 0.025 : 0.035)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )

            shape.fill(Color.white.opacity(washAlpha))

            shape.fill(
                LinearGradient(
                    colors: [tint.opacity(tintAlpha), Color.clear],
                    startPoint: .topLeading,
                    endPoint: .center
                )
            )

            shape.strokeBorder(
                LinearGradient(
                    colors: [
                        Color.white.opacity(topRimAlpha),
                        Color.white.opacity(bottomRimAlpha)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: 0.8
            )
        }
    }
}
