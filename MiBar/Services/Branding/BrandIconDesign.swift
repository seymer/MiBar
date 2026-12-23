import CoreGraphics
import Foundation

/// 品牌 App 图标的共享设计参数：直接复用菜单栏图标样式，按当前台灯开关状态在「橙色亮起 / 白色熄灭」间过渡。
nonisolated enum BrandIconDesign {
    struct RGB: Sendable {
        let r: CGFloat
        let g: CGFloat
        let b: CGFloat
        let a: CGFloat

        init(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) {
            self.r = r
            self.g = g
            self.b = b
            self.a = a
        }
    }

    /// 与 macOS 应用图标比例一致的圆角半径。
    static let cornerRadiusRatio: CGFloat = 0.2237
    /// 图标最大占位比例（用于计算 SF Symbol 字号与裁切）。
    static let symbolBoxRatio: CGFloat = 0.58

    /// 各样式在方形画布中的最大占位比例；圆环灯泡符号自带较大留白，需要放大以与其他样式视觉等大。
    static func symbolBoxRatio(style: MenuBarIconStyle) -> CGFloat {
        switch style {
        case .circleBulb: return 0.75
        case .bulb, .led, .deskLamp, .tableLamp: return symbolBoxRatio
        }
    }

    static let offPrimary = RGB(0.94, 0.94, 0.96)
    static let litPrimary = RGB(1.0, 0.68, 0.32)
    static let offSecondary = RGB(0.86, 0.86, 0.88)
    static let litSecondary = RGB(1.0, 0.93, 0.82)
    static let backgroundTop = RGB(0.19, 0.20, 0.23)
    static let backgroundBottom = RGB(0.07, 0.08, 0.10)

    static func clampedLit(_ lit: CGFloat) -> CGFloat {
        min(max(lit, 0), 1)
    }

    static func lerp(_ a: RGB, _ b: RGB, _ t: CGFloat) -> RGB {
        let p = clampedLit(t)
        return RGB(
            a.r + (b.r - a.r) * p,
            a.g + (b.g - a.g) * p,
            a.b + (b.b - a.b) * p,
            a.a + (b.a - a.a) * p
        )
    }

    static func primary(lit: CGFloat) -> RGB {
        lerp(offPrimary, litPrimary, lit)
    }

    static func secondary(style: MenuBarIconStyle, lit: CGFloat) -> RGB {
        if style == .circleBulb {
            let p = primary(lit: lit)
            return RGB(p.r, p.g, p.b, 0.45)
        }
        return lerp(offSecondary, litSecondary, lit)
    }

    /// 各 SF Symbol 在方形画布中的字号比例（由预览调校，圆环灯泡需要放大以抵消符号自身留白与细环视觉收缩）。
    static func symbolPointSizeRatio(style: MenuBarIconStyle) -> CGFloat {
        switch style {
        case .circleBulb: return 0.64
        case .bulb, .led, .deskLamp, .tableLamp: return 0.45
        }
    }
}
