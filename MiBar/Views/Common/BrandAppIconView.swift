import SwiftUI

/// 品牌 App 图标视图：使用当前选中的菜单栏图标样式；深色模式亮起橙色，浅色模式熄灭为白色。
/// 通过 `Animatable` 支持外观切换时的平滑渐亮 / 渐灭过渡。
struct BrandAppIconView: View, Animatable {
    let style: MenuBarIconStyle
    let size: CGFloat
    var litFraction: CGFloat

    var animatableData: CGFloat {
        get { litFraction }
        set { litFraction = newValue }
    }

    var body: some View {
        let lit = BrandIconDesign.clampedLit(litFraction)
        let primary = BrandIconDesign.primary(lit: lit).color
        let secondary = BrandIconDesign.secondary(style: style, lit: lit).color
        let glowBase = BrandIconDesign.litPrimary.color

        ZStack {
            RoundedRectangle(cornerRadius: size * BrandIconDesign.cornerRadiusRatio, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [BrandIconDesign.backgroundTop.color, BrandIconDesign.backgroundBottom.color],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )

            if lit > 0.001 {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [
                                glowBase.opacity(0.42 * lit),
                                glowBase.opacity(0.12 * lit),
                                glowBase.opacity(0)
                            ],
                            center: .center,
                            startRadius: 0,
                            endRadius: size * 0.42
                        )
                    )
                    .frame(width: size * 0.84, height: size * 0.84)
                    .offset(y: size * 0.02)
            }

            Image(systemName: style.onSymbolName)
                .font(.system(size: size * BrandIconDesign.symbolPointSizeRatio(style: style), weight: .medium))
                .symbolRenderingMode(.palette)
                .foregroundStyle(primary, secondary)
                .shadow(color: glowBase.opacity(0.35 * lit), radius: size * 0.05)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// 跟随界面明暗外观自动在橙色亮起与白色熄灭之间过渡的品牌图标。
struct AdaptiveBrandAppIconView: View {
    let style: MenuBarIconStyle
    let size: CGFloat
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        BrandAppIconView(
            style: style,
            size: size,
            litFraction: colorScheme == .dark ? 1 : 0
        )
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.65), value: colorScheme)
    }
}

private extension BrandIconDesign.RGB {
    var color: Color {
        Color(.sRGB, red: Double(r), green: Double(g), blue: Double(b), opacity: Double(a))
    }
}
