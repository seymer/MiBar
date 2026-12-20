import SwiftUI

/// 使用统计页：展示近 7 天开灯时长与常用模式（基于后台同步采样估算）。
struct UsageStatisticsView: View {
    let onBack: () -> Void
    var showsBackButton: Bool = true

    private var usageStore: LightUsageStore { .shared }
    @State private var isBackHovered = false

    private var recentDays: [LightUsageDay] {
        usageStore.tracker.recentDays(7)
    }

    private var todayKey: String {
        LightUsageTracker.dayKey(for: Date())
    }

    private var today: LightUsageDay {
        recentDays.first ?? LightUsageDay(date: todayKey)
    }

    private var weekTotalSeconds: Double {
        LightUsageTracker.totalOnSeconds(in: recentDays)
    }

    private var favoriteMode: (title: String, seconds: Double)? {
        LightUsageTracker.favoriteMode(in: recentDays)
    }

    private var maxDaySeconds: Double {
        max(recentDays.map(\.onSeconds).max() ?? 0, 1)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if showsBackButton {
                headerBar
            }

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 12) {
                    summaryCard
                    daysCard
                    Text(String(localized: "统计基于后台约 5 秒一次的状态同步采样估算，仅记录 MiBar 运行期间且采样间隔不超过 15 秒的连续开灯时段；数据仅供参考。"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxHeight: showsBackButton ? 420 : .infinity)
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 8) {
            Button {
                withAnimation { onBack() }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 12, weight: .semibold))
                    Text(String(localized: "列表"))
                        .font(.system(size: 13, weight: .medium))
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, 8)
                .frame(height: 32)
                .background {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(isBackHovered ? Color.primary.opacity(0.08) : Color.clear)
                }
            }
            .buttonStyle(.plain)
            .onHover { isBackHovered = $0 }

            Spacer(minLength: 4)

            Text(String(localized: "台灯使用统计"))
                .font(.system(size: 14.5, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)

            Spacer(minLength: 4)

            Color.clear.frame(width: 52, height: 32)
        }
    }

    // MARK: - Summary

    private var summaryCard: some View {
        HStack(spacing: 0) {
            summaryItem(title: String(localized: "今日开灯"), value: LightUsageFormat.durationText(seconds: today.onSeconds), icon: "sun.max.fill")
            Divider().frame(height: 30)
            summaryItem(title: String(localized: "近 7 天"), value: LightUsageFormat.durationText(seconds: weekTotalSeconds), icon: "calendar")
            Divider().frame(height: 30)
            summaryItem(title: String(localized: "常用模式"), value: favoriteMode?.title ?? String(localized: "暂无"), icon: "lightbulb.fill")
        }
        .padding(.vertical, 14)
        .background {
            SettingsCardBackground(tint: MiBarDesign.Palette.lamp)
        }
        .overlay {
            RoundedRectangle(cornerRadius: MiBarDesign.Radius.large, style: .continuous)
                .strokeBorder(MiBarDesign.Palette.lamp.opacity(0.15), lineWidth: 0.8)
        }
    }

    private func summaryItem(title: String, value: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.orange)
                Text(title)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }
            Text(value)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Recent Days

    private var daysCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(MiBarDesign.Palette.lamp.opacity(0.13))
                    Image(systemName: "chart.bar.xaxis")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(MiBarDesign.Palette.lamp)
                }
                .frame(width: 24, height: 24)
                Text(String(localized: "最近 7 天"))
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.primary)
                Spacer()
                if weekTotalSeconds == 0 {
                    Text(String(localized: "暂无开灯记录"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                }
            }

            ForEach(recentDays) { day in
                dayRow(day, isToday: day.date == todayKey)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            SettingsCardBackground(tint: MiBarDesign.Palette.lamp)
        }
        .overlay {
            RoundedRectangle(cornerRadius: MiBarDesign.Radius.large, style: .continuous)
                .strokeBorder(MiBarDesign.Palette.lamp.opacity(0.15), lineWidth: 0.8)
        }
    }

    private func dayRow(_ day: LightUsageDay, isToday: Bool) -> some View {
        HStack(spacing: 8) {
            Text(isToday ? String(localized: "今天") : String(day.date.suffix(5)))
                .font(.system(size: 11, weight: isToday ? .semibold : .regular, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(isToday ? .primary : .secondary)
                .frame(width: 40, alignment: .leading)

            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.06))
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [Color.orange.opacity(0.85), Color.yellow.opacity(0.75)],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: barWidth(day: day, totalWidth: proxy.size.width))
                }
            }
            .frame(height: 7)

            Text(LightUsageFormat.durationText(seconds: day.onSeconds))
                .font(.system(size: 10.5, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(day.onSeconds > 0 ? .primary : .tertiary)
                .frame(width: 96, alignment: .trailing)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(height: 22)
    }

    private func barWidth(day: LightUsageDay, totalWidth: CGFloat) -> CGFloat {
        guard day.onSeconds > 0, totalWidth > 0 else { return 0 }
        let ratio = min(max(day.onSeconds / maxDaySeconds, 0), 1)
        return max(4, totalWidth * CGFloat(ratio))
    }
}
