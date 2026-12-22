import AppIntents
import SwiftUI
import WidgetKit

/// MiBar 桌面小组件：展示台灯开关状态与主温湿度计读数，并提供快捷开关按钮。
struct MiBarStatusWidget: Widget {
    let kind: String = "MiBarStatusWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: MiBarWidgetProvider()) { entry in
            MiBarStatusWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName(String(localized: "MiBar 台灯与温湿度"))
        .description(String(localized: "查看台灯开关状态与温湿度计读数，并可直接切换台灯。"))
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

nonisolated struct MiBarWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?
}

nonisolated struct MiBarWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> MiBarWidgetEntry {
        MiBarWidgetEntry(date: Date(), snapshot: .preview)
    }

    func getSnapshot(in context: Context, completion: @escaping (MiBarWidgetEntry) -> Void) {
        let stored = WidgetSharedStore.shared.loadSnapshot()
        let snapshot = stored ?? (context.isPreview ? .preview : nil)
        completion(MiBarWidgetEntry(date: Date(), snapshot: snapshot))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<MiBarWidgetEntry>) -> Void) {
        let now = Date()
        let entry = MiBarWidgetEntry(date: now, snapshot: WidgetSharedStore.shared.loadSnapshot())
        // 主应用在状态变化时会主动刷新时间线，这里保留 5 分钟兜底刷新。
        let timeline = Timeline(entries: [entry], policy: .after(now.addingTimeInterval(300)))
        completion(timeline)
    }
}

extension WidgetSnapshot {
    /// 小组件预览与占位数据（不写入共享存储）。
    nonisolated static let preview = WidgetSnapshot(
        lampConfigured: true,
        lampName: String(localized: "米家台灯2 清视版"),
        lampIsOn: true,
        brightness: 80,
        colorTemperature: 4_000,
        thermometerConfigured: true,
        thermometerName: String(localized: "书桌"),
        temperature: 24.5,
        humidity: 55,
        battery: 80,
        updatedAt: Date()
    )
}

struct MiBarStatusWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: MiBarWidgetEntry

    var body: some View {
        switch family {
        case .systemMedium:
            mediumView
        default:
            smallView
        }
    }

    private var snapshot: WidgetSnapshot? { entry.snapshot }

    private var lampSymbol: String {
        snapshot?.lampIsOn == true ? "lightbulb.fill" : "lightbulb"
    }

    private var lampTint: Color {
        snapshot?.lampIsOn == true ? .orange : .secondary
    }

    private var lampTitle: String {
        guard let snapshot, snapshot.lampConfigured else { return String(localized: "台灯未配置") }
        return snapshot.lampIsOn ? String(localized: "台灯已开启") : String(localized: "台灯已关闭")
    }

    private var lampDetail: String? {
        guard let snapshot, snapshot.lampConfigured, snapshot.lampIsOn else { return nil }
        return String(localized: "亮度 \(snapshot.brightness)% · \(snapshot.colorTemperature)K")
    }

    private var thermometerTitle: String {
        guard let snapshot, snapshot.thermometerConfigured else { return String(localized: "温湿度计未配置") }
        if snapshot.temperature == nil && snapshot.humidity == nil {
            return String(localized: "等待读数")
        }
        return snapshot.thermometerName?.isEmpty == false ? (snapshot.thermometerName ?? String(localized: "温湿度计")) : String(localized: "温湿度计")
    }

    private var temperatureText: String {
        guard let temperature = snapshot?.temperature else { return "--.-°C" }
        return String(format: "%.1f°C", temperature)
    }

    private var humidityText: String {
        guard let humidity = snapshot?.humidity else { return "--%" }
        return String(format: "%.0f%%", humidity)
    }

    private var hasThermometerReading: Bool {
        snapshot?.temperature != nil || snapshot?.humidity != nil
    }

    private var toggleAccessibilityLabel: String {
        snapshot?.lampIsOn == true ? String(localized: "关闭台灯") : String(localized: "开启台灯")
    }

    private var smallView: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: lampSymbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(lampTint)
                Text(lampTitle)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                Spacer(minLength: 0)
                if snapshot?.lampConfigured == true {
                    Button(intent: ToggleLampIntent()) {
                        Image(systemName: "power")
                            .font(.system(size: 10, weight: .bold))
                            .frame(minWidth: 30, minHeight: 30)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(6)
                    .contentShape(Rectangle())
                    .accessibilityLabel(toggleAccessibilityLabel)
                }
            }

            if let lampDetail {
                Text(lampDetail)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }

            if let otherOn = snapshot?.otherOnCount, otherOn > 0 {
                Text(String(localized: "另有 \(otherOn) 盏台灯开启"))
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.orange)
                    .lineLimit(1)
            }

            Spacer(minLength: 2)

            Divider()

            thermometerCompactSection
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var thermometerCompactSection: some View {
        VStack(alignment: .leading, spacing: 3) {
            if hasThermometerReading {
                HStack(spacing: 5) {
                    Image(systemName: "thermometer.medium")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.orange)
                    Text(temperatureText)
                        .font(.system(size: 12, weight: .semibold))
                    Spacer(minLength: 0)
                    Image(systemName: "humidity.fill")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.blue)
                    Text(humidityText)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            } else {
                Text(thermometerTitle)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    private var mediumView: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Image(systemName: lampSymbol)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(lampTint)
                    Text(lampTitle)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                }

                if let lampDetail {
                    Text(lampDetail)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                if let otherOn = snapshot?.otherOnCount, otherOn > 0 {
                    Text(String(localized: "另有 \(otherOn) 盏台灯开启"))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)

                if snapshot?.lampConfigured == true {
                    Button(intent: ToggleLampIntent()) {
                        Label(snapshot?.lampIsOn == true ? String(localized: "关闭台灯") : String(localized: "开启台灯"), systemImage: "power")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel(toggleAccessibilityLabel)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Divider()

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5) {
                    Image(systemName: "thermometer.medium")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.orange)
                    Text(thermometerTitle)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                if hasThermometerReading {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(temperatureText)
                            .font(.system(size: 18, weight: .semibold, design: .rounded))
                        Text(humidityText)
                            .font(.system(size: 14, weight: .medium, design: .rounded))
                            .foregroundStyle(.secondary)
                    }
                    if let battery = snapshot?.battery {
                        Label("\(battery)%", systemImage: "battery.75percent")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.tertiary)
                    }
                } else {
                    Text(String(localized: "等待读数"))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
