import Foundation

/// 温湿度历史导出格式。
nonisolated enum ThermometerHistoryExportFormat: String, Sendable {
    case csv
    case json

    var fileExtension: String { rawValue }

    var displayName: String {
        switch self {
        case .csv: return "CSV"
        case .json: return "JSON"
        }
    }
}

/// 温湿度历史导出（CSV / JSON）。纯逻辑，便于单元测试。
nonisolated enum ThermometerHistoryExporter {
    /// 生成 CSV 文本（不含 BOM）；按时间升序排列，缺失指标留空。
    static func csv(records: [ThermometerHistoryRecord], deviceName: String, deviceMAC: String) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        let posix = Locale(identifier: "en_US_POSIX")

        var lines = ["timestamp,device_name,device_mac,temperature_c,humidity_percent,battery_percent"]
        for record in records.sorted(by: { $0.timestamp < $1.timestamp }) {
            let fields = [
                formatter.string(from: record.timestamp),
                escapeCSVField(deviceName),
                escapeCSVField(deviceMAC),
                record.temperature.map { String(format: "%.1f", locale: posix, $0) } ?? "",
                record.humidity.map { String(format: "%.0f", locale: posix, $0) } ?? "",
                record.battery.map(String.init) ?? "",
            ]
            lines.append(fields.joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// 生成 JSON 数据（字段名稳定、按键排序、时间 ISO8601）。
    static func json(
        records: [ThermometerHistoryRecord],
        deviceName: String,
        deviceMAC: String,
        exportedAt: Date = Date()
    ) throws -> Data {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        let payload = JSONPayload(
            exportedAt: formatter.string(from: exportedAt),
            device: JSONPayload.Device(name: deviceName, mac: deviceMAC),
            records: records.sorted(by: { $0.timestamp < $1.timestamp }).map { record in
                JSONPayload.Record(
                    timestamp: formatter.string(from: record.timestamp),
                    temperature: record.temperature,
                    humidity: record.humidity,
                    battery: record.battery
                )
            }
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(payload)
    }

    /// 按格式生成可写入文件的数据；CSV 带 UTF-8 BOM 以兼容 Excel 中文显示。
    static func data(
        records: [ThermometerHistoryRecord],
        deviceName: String,
        deviceMAC: String,
        format: ThermometerHistoryExportFormat,
        exportedAt: Date = Date()
    ) throws -> Data {
        switch format {
        case .csv:
            let text = csv(records: records, deviceName: deviceName, deviceMAC: deviceMAC)
            return Data([0xEF, 0xBB, 0xBF]) + Data(text.utf8)
        case .json:
            return try json(records: records, deviceName: deviceName, deviceMAC: deviceMAC, exportedAt: exportedAt)
        }
    }

    /// 生成默认导出文件名，例如 `MiBar-温湿度-书桌-AABBCCDDEEFF-2026-12-20.csv`。
    static func fileName(
        deviceName: String,
        mac: String,
        format: ThermometerHistoryExportFormat,
        date: Date = Date()
    ) -> String {
        let day = LightUsageTracker.dayKey(for: date)
        let safeName = sanitizeFileName(deviceName)
        let safeMAC = mac.replacingOccurrences(of: ":", with: "").uppercased()
        var parts = ["MiBar", String(localized: "温湿度")]
        if !safeName.isEmpty { parts.append(safeName) }
        if !safeMAC.isEmpty { parts.append(safeMAC) }
        parts.append(day)
        return parts.joined(separator: "-") + "." + format.fileExtension
    }

    /// 转义 CSV 字段：包含逗号、引号、换行或首尾空白时加双引号，内部引号双写。
    static func escapeCSVField(_ field: String) -> String {
        let needsQuoting = field.contains(",")
            || field.contains("\"")
            || field.contains("\n")
            || field.contains("\r")
            || field.hasPrefix(" ")
            || field.hasSuffix(" ")
        guard needsQuoting else { return field }
        return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    /// 清理文件名中的非法字符。
    static func sanitizeFileName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let illegal = CharacterSet(charactersIn: "/\\:*?\"<>|")
        let cleaned = trimmed.components(separatedBy: illegal).joined(separator: "-")
        let collapsed = cleaned.replacingOccurrences(of: " ", with: "-")
        return String(collapsed.prefix(40))
    }

    private struct JSONPayload: Codable, Sendable {
        struct Device: Codable, Sendable {
            let name: String
            let mac: String
        }

        struct Record: Codable, Sendable {
            let timestamp: String
            let temperature: Double?
            let humidity: Double?
            let battery: Int?
        }

        let exportedAt: String
        let device: Device
        let records: [Record]
    }
}
