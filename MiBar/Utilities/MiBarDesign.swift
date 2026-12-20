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
