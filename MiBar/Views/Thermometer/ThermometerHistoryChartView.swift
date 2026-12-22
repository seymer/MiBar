import AppKit
import Charts
import SwiftUI
import UniformTypeIdentifiers

/// 历史图表查看的指标类型
enum HistoryChartMetric: String, CaseIterable, Identifiable, Sendable {
    case temperature
    case humidity

    var id: String { rawValue }

    var title: String {
        switch self {
        case .temperature: return String(localized: "温度")
        case .humidity: return String(localized: "湿度")
        }
    }

    var icon: String {
        switch self {
        case .temperature: return "thermometer.medium"
        case .humidity: return "humidity"
        }
    }

    var unit: String {
        switch self {
        case .temperature: return "°C"
        case .humidity: return "%"
        }
    }

    var themeColor: Color {
        switch self {
        case .temperature: return .orange
        case .humidity: return .cyan
        }
    }
}

/// 温湿度传感器专属历史趋势图表 Section 组件
struct ThermometerHistoryChartView: View {
    private struct ChartData {
        var key: String = ""
        var records: [ThermometerHistoryRecord] = []
        var validRecords: [ThermometerHistoryRecord] = []
        var stats: ThermometerHistoryStats = .empty
    }

    let mac: String
    @Bindable var store: ThermometerStore

    @State private var selectedMetric: HistoryChartMetric = .temperature
    @State private var selectedRange: HistoryTimeRange = .last24Hours
    @State private var hoveredDate: Date? = nil
    @State private var exportMessage: String? = nil
    @State private var chartCache: [String: ChartData] = [:]

    private var revisionKey: String {
        "\(mac)|\(store.historyRevision)"
    }

    private var cacheKey: String {
        "\(revisionKey)|\(selectedRange.rawValue)|\(selectedMetric.rawValue)"
    }

    var body: some View {
        // 首次渲染同步计算一次；缓存建立后切换 range/metric 只做字典查找，避免切换卡顿。
        let cached = chartCache[cacheKey]
        let cacheReady = !chartCache.isEmpty
        let currentRecords = cached?.records ?? (cacheReady ? [] : store.history(for: mac, range: selectedRange))
        let validRecords = cached?.validRecords ?? (cacheReady ? [] : Self.filtered(currentRecords, metric: selectedMetric))
        let currentStats = cached?.stats ?? (cacheReady ? .empty : store.historyStats(from: currentRecords))
        let hoveredRecord: ThermometerHistoryRecord? = hoveredDate.flatMap { date in
            validRecords.min(by: { abs($0.timestamp.timeIntervalSince(date)) < abs($1.timestamp.timeIntervalSince(date)) })
        }

        VStack(alignment: .leading, spacing: 8) {
            // MARK: - Header & Controls
            headerControls(hasRecords: !currentRecords.isEmpty)

            if let exportMessage {
                Text(exportMessage)
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            // MARK: - Stats Summary / Hover Readout Bar
            if !currentRecords.isEmpty {
                statsSummaryBar(
                    recordsCount: currentRecords.count,
                    stats: currentStats,
                    hoveredRecord: hoveredRecord
                )
            }

            // MARK: - Chart Content
            chartContainer(validRecords: validRecords, hoveredRecord: hoveredRecord)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(chartAccessibilityLabel(records: validRecords, stats: currentStats))
        .padding(10)
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.035))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.8)
        }
        .task(id: revisionKey) {
            var cache: [String: ChartData] = [:]
            for range in HistoryTimeRange.allCases {
                let records = store.history(for: mac, range: range)
                let stats = store.historyStats(from: records)
                for metric in HistoryChartMetric.allCases {
                    let key = "\(revisionKey)|\(range.rawValue)|\(metric.rawValue)"
                    cache[key] = ChartData(
                        key: key,
                        records: records,
                        validRecords: Self.filtered(records, metric: metric),
                        stats: stats
                    )
                }
            }
            chartCache = cache
        }
    }

    private static func filtered(
        _ records: [ThermometerHistoryRecord],
        metric: HistoryChartMetric
    ) -> [ThermometerHistoryRecord] {
        records.filter { record in
            switch metric {
            case .temperature: return record.temperature != nil
            case .humidity: return record.humidity != nil
            }
        }
    }

    private func chartAccessibilityLabel(
        records: [ThermometerHistoryRecord],
        stats: ThermometerHistoryStats
    ) -> String {
        guard !records.isEmpty else {
            return String(localized: "环境历史趋势，暂无数据")
        }
        // 最新值取该指标的所有记录中最后一个非空值；极值/均值来自 stats。
        let latest: String
        let minText: String
        let maxText: String
        let avgText: String
        switch selectedMetric {
        case .temperature:
            let values = records.compactMap { $0.temperature }
            latest = values.last.map { String(format: "%.1f°C", $0) } ?? "--"
            minText = stats.minTemperature.map { String(format: "%.1f°C", $0) } ?? "--"
            maxText = stats.maxTemperature.map { String(format: "%.1f°C", $0) } ?? "--"
            avgText = stats.avgTemperature.map { String(format: "%.1f°C", $0) } ?? "--"
        case .humidity:
            let values = records.compactMap { $0.humidity }
            latest = values.last.map { String(format: "%.0f%%", $0) } ?? "--"
            minText = stats.minHumidity.map { String(format: "%.0f%%", $0) } ?? "--"
            maxText = stats.maxHumidity.map { String(format: "%.0f%%", $0) } ?? "--"
            avgText = stats.avgHumidity.map { String(format: "%.0f%%", $0) } ?? "--"
        }
        return String(
            localized: "环境历史趋势：\(selectedMetric.title)，\(selectedRange.title)。最新 \(latest)，最低 \(minText)，平均 \(avgText)，最高 \(maxText)"
        )
    }

    // MARK: - Header Controls

    private func headerControls(hasRecords: Bool) -> some View {
        VStack(spacing: 6) {
            HStack {
                HStack(spacing: 4) {
                    Image(systemName: "chart.xyaxis.line")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(selectedMetric.themeColor)
                    Text(String(localized: "环境历史趋势"))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.primary)
                }

                Spacer()

                // 导出当前时间范围的历史数据（CSV / JSON）
                Menu {
                    Button(String(localized: "导出 CSV…")) { exportHistory(format: .csv) }
                    Button(String(localized: "导出 JSON…")) { exportHistory(format: .json) }
                } label: {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(hasRecords ? Color.secondary : Color.secondary.opacity(0.4))
                        .frame(width: 22, height: 20)
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .disabled(!hasRecords)
                .help(String(localized: "导出当前时间范围的历史数据（CSV / JSON）"))

                // 指标切换 (温度 / 湿度)
                HStack(spacing: 2) {
                    ForEach(HistoryChartMetric.allCases) { metric in
                        Button {
                            selectedMetric = metric
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: metric.icon)
                                    .font(.system(size: 9))
                                Text(metric.title)
                                    .font(.system(size: 10, weight: selectedMetric == metric ? .semibold : .regular))
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2.5)
                            .background {
                                if selectedMetric == metric {
                                    Capsule()
                                        .fill(metric.themeColor.opacity(0.18))
                                }
                            }
                            .foregroundStyle(selectedMetric == metric ? metric.themeColor : .secondary)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .contentShape(Rectangle())
                    }
                }
                .padding(2)
                .background(Capsule().fill(Color.primary.opacity(0.05)))
            }

            // 时间范围选择胶囊 (1小时 / 24小时 / 7天 / 30天)
            HStack(spacing: 4) {
                ForEach(HistoryTimeRange.allCases, id: \.self) { range in
                        Button {
                            selectedRange = range
                        } label: {
                            Text(range.title)
                                .font(.system(size: 9.5, weight: selectedRange == range ? .semibold : .regular))
                                .foregroundStyle(selectedRange == range ? .primary : .secondary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 5)
                                .background {
                                    if selectedRange == range {
                                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                                            .fill(Color.primary.opacity(0.1))
                                    }
                                }
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                }
            }
            .padding(2)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.035)))
        }
    }

    // MARK: - Stats Summary Bar

    private func statsSummaryBar(
        recordsCount: Int,
        stats: ThermometerHistoryStats,
        hoveredRecord: ThermometerHistoryRecord?
    ) -> some View {
        HStack(spacing: 8) {
            if let hoveredRecord {
                let valueText: String = {
                    switch selectedMetric {
                    case .temperature:
                        return hoveredRecord.temperature.map { String(format: "%.1f°C", $0) } ?? "--"
                    case .humidity:
                        return hoveredRecord.humidity.map { String(format: "%.0f%%", $0) } ?? "--"
                    }
                }()

                HStack(spacing: 5) {
                    Circle()
                        .fill(selectedMetric.themeColor)
                        .frame(width: 5, height: 5)

                    Text(valueText)
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(selectedMetric.themeColor)

                    Text("·")
                        .font(.system(size: 9))
                        .foregroundStyle(.tertiary)

                    Text(hoveredRecord.timestamp, format: hoverTimestampFormat(for: selectedRange))
                        .font(.system(size: 9.5, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }

                Spacer()
            } else {
                switch selectedMetric {
                case .temperature:
                    statPill(title: String(localized: "最低"), value: stats.minTemperature.map { String(format: "%.1f°C", $0) } ?? "--")
                    statPill(title: String(localized: "平均"), value: stats.avgTemperature.map { String(format: "%.1f°C", $0) } ?? "--")
                    statPill(title: String(localized: "最高"), value: stats.maxTemperature.map { String(format: "%.1f°C", $0) } ?? "--")
                case .humidity:
                    statPill(title: String(localized: "最低"), value: stats.minHumidity.map { String(format: "%.0f%%", $0) } ?? "--")
                    statPill(title: String(localized: "平均"), value: stats.avgHumidity.map { String(format: "%.0f%%", $0) } ?? "--")
                    statPill(title: String(localized: "最高"), value: stats.maxHumidity.map { String(format: "%.0f%%", $0) } ?? "--")
                }

                Spacer()

                Text(String(localized: "\(recordsCount) 点"))
                    .font(.system(size: 8.5))
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(height: 15)
        .padding(.horizontal, 2)
    }

    private func statPill(title: String, value: String) -> some View {
        HStack(spacing: 3) {
            Text(title)
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.primary)
        }
    }

    private func hoverTimestampFormat(for range: HistoryTimeRange) -> Date.FormatStyle {
        switch range {
        case .last1Hour, .last24Hours:
            return .dateTime.hour().minute()
        case .last7Days, .last30Days:
            return .dateTime.month().day().hour().minute()
        }
    }

    // MARK: - Chart Container

    @ViewBuilder
    private func chartContainer(
        validRecords: [ThermometerHistoryRecord],
        hoveredRecord: ThermometerHistoryRecord?
    ) -> some View {
        if validRecords.isEmpty {
            emptyChartPlaceholder
        } else {
            chartView(validRecords: validRecords, hoveredRecord: hoveredRecord)
                .frame(height: 120)
                .padding(.top, 4)
        }
    }

    private func chartView(
        validRecords: [ThermometerHistoryRecord],
        hoveredRecord: ThermometerHistoryRecord?
    ) -> some View {
        let values: [Double] = validRecords.compactMap {
            selectedMetric == .temperature ? $0.temperature : $0.humidity
        }
        let minValue = (values.min() ?? 0)
        let maxValue = (values.max() ?? 100)
        let yDomainPadding = selectedMetric == .temperature ? 1.0 : 3.0
        let yLower = selectedMetric == .humidity ? max(0, minValue - yDomainPadding) : (minValue - yDomainPadding)
        let yUpper = selectedMetric == .humidity ? min(100, maxValue + yDomainPadding) : (maxValue + yDomainPadding)

        let color = selectedMetric.themeColor

        return Chart {
            ForEach(validRecords) { record in
                let val: Double = (selectedMetric == .temperature ? record.temperature : record.humidity) ?? 0

                // 面积渐变
                AreaMark(
                    x: .value(String(localized: "时间"), record.timestamp),
                    yStart: .value(String(localized: "基准"), yLower),
                    yEnd: .value(String(localized: "数值"), val)
                )
                .interpolationMethod(.monotone)
                .foregroundStyle(
                    LinearGradient(
                        colors: [color.opacity(0.28), color.opacity(0.01)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )

                // 折线
                LineMark(
                    x: .value(String(localized: "时间"), record.timestamp),
                    y: .value(String(localized: "数值"), val)
                )
                .interpolationMethod(.monotone)
                .foregroundStyle(color)
                .lineStyle(StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
            }

            // Hover 悬浮指针标尺
            if let target = hoveredRecord {
                let targetVal = (selectedMetric == .temperature ? target.temperature : target.humidity) ?? 0

                RuleMark(x: .value(String(localized: "选中时间"), target.timestamp))
                    .foregroundStyle(color.opacity(0.4))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))

                PointMark(
                    x: .value(String(localized: "选中时间"), target.timestamp),
                    y: .value(String(localized: "选中数值"), targetVal)
                )
                .symbolSize(36)
                .foregroundStyle(color)
            }
        }
        .chartYScale(domain: yLower...yUpper)
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 2]))
                    .foregroundStyle(Color.primary.opacity(0.07))
                AxisTick(stroke: StrokeStyle(lineWidth: 0.5))
                    .foregroundStyle(Color.primary.opacity(0.15))
                AxisValueLabel(format: xAxisFormat(for: selectedRange))
                    .font(.system(size: 8.5, design: .rounded))
                    .foregroundStyle(Color.secondary)
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 2]))
                    .foregroundStyle(Color.primary.opacity(0.07))
                AxisValueLabel {
                    if let doubleVal = value.as(Double.self) {
                        Text(String(format: selectedMetric == .temperature ? "%.0f°" : "%.0f%%", doubleVal))
                            .font(.system(size: 8, design: .rounded))
                            .foregroundStyle(Color.secondary)
                    }
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geo in
                Rectangle()
                    .fill(.clear)
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let location):
                            guard let plotFrame = proxy.plotFrame else { return }
                            let xPos = location.x - geo[plotFrame].origin.x
                            if let date: Date = proxy.value(atX: xPos) {
                                hoveredDate = date
                            }
                        case .ended:
                            hoveredDate = nil
                        }
                    }
            }
        }
    }

    private func xAxisFormat(for range: HistoryTimeRange) -> Date.FormatStyle {
        switch range {
        case .last1Hour, .last24Hours:
            return .dateTime.hour().minute()
        case .last7Days, .last30Days:
            return .dateTime.month().day()
        }
    }

    // MARK: - Export

    /// 导出当前时间范围的历史数据为 CSV / JSON，使用系统保存面板选择位置。
    private func exportHistory(format: ThermometerHistoryExportFormat) {
        let records = store.history(for: mac, range: selectedRange)
        guard !records.isEmpty else { return }
        let deviceName = store.devices.first(where: { $0.normalizedMAC == mac })?.name ?? String(localized: "温湿度计")
        let deviceMAC = mac
        let panel = NSSavePanel()
        panel.title = String(localized: "导出温湿度历史（\(format.displayName)）")
        panel.canCreateDirectories = true
        panel.allowedContentTypes = format == .csv ? [.commaSeparatedText] : [.json]
        panel.nameFieldStringValue = ThermometerHistoryExporter.fileName(
            deviceName: deviceName,
            mac: deviceMAC,
            format: format,
            date: Date()
        )
        panel.begin { response in
            let url = panel.url
            Task { @MainActor in
                guard response == .OK, let url else { return }
                do {
                    let data = try ThermometerHistoryExporter.data(
                        records: records,
                        deviceName: deviceName,
                        deviceMAC: deviceMAC,
                        format: format,
                        exportedAt: Date()
                    )
                    try data.write(to: url, options: .atomic)
                    self.showExportMessage(String(localized: "已导出 \(records.count) 条到 \(url.lastPathComponent)"))
                } catch {
                    self.showExportMessage(String(localized: "导出失败：\(error.localizedDescription)"))
                }
            }
        }
    }

    private func showExportMessage(_ message: String) {
        exportMessage = message
        Task {
            try? await Task.sleep(for: .seconds(3))
            if exportMessage == message {
                exportMessage = nil
            }
        }
    }

    // MARK: - Empty State

    private var emptyChartPlaceholder: some View {
        VStack(spacing: 6) {
            Image(systemName: "waveform.path.ecg")
                .font(.system(size: 20))
                .foregroundStyle(.tertiary)
                .padding(.top, 8)

            Text(String(localized: "暂无此时间段的采样记录"))
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)

            Text(String(localized: "周围蓝牙广播读数到达后将自动绘制连续曲线"))
                .font(.system(size: 9))
                .foregroundStyle(.tertiary)
                .padding(.bottom, 8)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
    }
}
