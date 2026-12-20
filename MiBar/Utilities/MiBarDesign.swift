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

/// 设置页卡片底层材质：淡色渐变 + 主题色浸润 + 顶部高光，与主面板玻璃卡片语言保持一致。
struct SettingsCardBackground: View {
    let tint: Color
    var cornerRadius: CGFloat = MiBarDesign.Radius.large

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(
                LinearGradient(
                    colors: [
                        Color.primary.opacity(0.055),
                        Color.primary.opacity(0.025)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [tint.opacity(0.09), Color.clear],
                            startPoint: .topLeading,
                            endPoint: .center
                        )
                    )
            }
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color.white.opacity(0.14), Color.clear],
                            startPoint: .top,
                            endPoint: .center
                        )
                    )
            }
    }
}
