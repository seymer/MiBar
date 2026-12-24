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
        let escapedName = escapeCSVField(deviceName)
        let escapedMAC = escapeCSVField(deviceMAC)
        let sorted = records.sorted(by: { $0.timestamp < $1.timestamp })

        var lines: [String] = []
        lines.reserveCapacity(sorted.count + 1)
        lines.append("timestamp,device_name,device_mac,temperature_c,humidity_percent,battery_percent")
        for record in sorted {
            let temperature = record.temperature.map { formatFixed($0, decimals: 1) } ?? ""
            let humidity = record.humidity.map { formatFixed($0, decimals: 0) } ?? ""
            let battery = record.battery.map(String.init) ?? ""
            lines.append(
                timestampString(record.timestamp) + "," + escapedName + "," + escapedMAC + ","
                    + temperature + "," + humidity + "," + battery
            )
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static let posixLocale = Locale(identifier: "en_US_POSIX")

    /// 等价于 `String(format: "%.1f"/"%.0f", locale: en_US_POSIX, value)`。
    /// 温湿度传感器值均为 0.1 步进的十进制数，这类值直接走 C printf；
    /// 其它任意小数回退到 NSString，保证边界舍入行为完全一致。
    private static func formatFixed(_ value: Double, decimals: Int) -> String {
        let scaled = value * 10
        let isTenthStep = value.isFinite && abs(scaled - scaled.rounded()) < 1e-9
        guard isTenthStep else {
            return String(
                format: decimals == 1 ? "%.1f" : "%.0f",
                locale: posixLocale,
                value
            )
        }
        return withUnsafeTemporaryAllocation(of: CChar.self, capacity: 64) { buffer in
            guard let base = buffer.baseAddress else { return "" }
            let format = decimals == 1 ? "%.1f" : "%.0f"
            let written: Int32 = withVaList([value] as [CVarArg]) { arguments in
                vsnprintf(base, buffer.count, format, arguments)
            }
            guard written >= 0, Int(written) < buffer.count else {
                return String(
                    format: format,
                    locale: posixLocale,
                    value
                )
            }
            return String(cString: base)
        }
    }

    /// 生成 JSON 数据（字段名稳定、按键排序、时间 ISO8601）。
    static func json(
        records: [ThermometerHistoryRecord],
        deviceName: String,
        deviceMAC: String,
        exportedAt: Date = Date()
    ) throws -> Data {
        let payload = JSONPayload(
            exportedAt: timestampString(exportedAt),
            device: JSONPayload.Device(name: deviceName, mac: deviceMAC),
            records: records.sorted(by: { $0.timestamp < $1.timestamp }).map { record in
                JSONPayload.Record(
                    timestamp: timestampString(record.timestamp),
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

    /// UTC ISO8601 秒级时间戳（等价于 `ISO8601DateFormatter` 的 `.withInternetDateTime`，避免逐条格式化开销）。
    private static func timestampString(_ date: Date) -> String {
        let seconds = date.timeIntervalSince1970.rounded(.down)
        if seconds.isFinite, seconds >= -62_167_219_200, seconds <= 253_402_300_799 {
            var time = time_t(seconds)
            var components = tm()
            if gmtime_r(&time, &components) != nil {
                let year = components.tm_year + 1900
                if year >= 0, year <= 9999 {
                    let month = components.tm_mon + 1
                    let day = components.tm_mday
                    let hour = components.tm_hour
                    let minute = components.tm_min
                    let second = components.tm_sec
                    return String(unsafeUninitializedCapacity: 20) { buffer in
                        buffer[0] = UInt8(year / 1000 % 10) + 0x30
                        buffer[1] = UInt8(year / 100 % 10) + 0x30
                        buffer[2] = UInt8(year / 10 % 10) + 0x30
                        buffer[3] = UInt8(year % 10) + 0x30
                        buffer[4] = 0x2D
                        buffer[5] = UInt8(month / 10) + 0x30
                        buffer[6] = UInt8(month % 10) + 0x30
                        buffer[7] = 0x2D
                        buffer[8] = UInt8(day / 10) + 0x30
                        buffer[9] = UInt8(day % 10) + 0x30
                        buffer[10] = 0x54
                        buffer[11] = UInt8(hour / 10) + 0x30
                        buffer[12] = UInt8(hour % 10) + 0x30
                        buffer[13] = 0x3A
                        buffer[14] = UInt8(minute / 10) + 0x30
                        buffer[15] = UInt8(minute % 10) + 0x30
                        buffer[16] = 0x3A
                        buffer[17] = UInt8(second / 10) + 0x30
                        buffer[18] = UInt8(second % 10) + 0x30
                        buffer[19] = 0x5A
                        return 20
                    }
                }
            }
        }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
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
