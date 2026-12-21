import Foundation

/// 单条 miIO 请求诊断记录（仅保留请求元数据，不包含 Token、密文或完整载荷）。
nonisolated struct MiIODiagnosticEntry: Identifiable, Sendable, Equatable {
    enum Outcome: Sendable, Equatable {
        case success
        case deviceError(code: Int, message: String?)
        case clientError(String)
        case transportError(String)
        case cancelled
    }

    let id: UUID
    let timestamp: Date
    let method: String
    let detail: String
    let durationMilliseconds: Int
    let outcome: Outcome

    init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        method: String,
        detail: String,
        durationMilliseconds: Int,
        outcome: Outcome
    ) {
        self.id = id
        self.timestamp = timestamp
        self.method = method
        self.detail = detail
        self.durationMilliseconds = max(0, durationMilliseconds)
        self.outcome = outcome
    }

    var isFailure: Bool {
        if case .success = outcome { return false }
        return true
    }

    var outcomeText: String {
        switch outcome {
        case .success:
            return String(localized: "成功")
        case let .deviceError(code, message):
            return String(localized: "设备错误 \(code)") + (message.map { "：\($0)" } ?? "")
        case let .clientError(message):
            return String(localized: "客户端错误：\(message)")
        case let .transportError(message):
            return String(localized: "通信失败：\(message)")
        case .cancelled:
            return String(localized: "已取消")
        }
    }
}

/// 属性参数摘要工具：把请求压缩成 siid/piid（写入附带简短值）文本，便于诊断面板展示。
nonisolated enum MiIODiagnosticDetail {
    /// 摘要 `get_properties` / `set_properties` 参数，例如 `siid2/piid1,2,3` 或 `siid2/piid2=50,piid15=0`。
    static func describe(_ params: [MiIOPropertyParameter]) -> String {
        guard !params.isEmpty else { return "-" }
        var groups: [(siid: Int, items: [String], hasValue: Bool)] = []
        for param in params {
            let item: String
            let hasValue = param.value != nil
            if let value = param.value {
                item = "piid\(param.piid)=\(describe(value))"
            } else {
                item = "\(param.piid)"
            }
            if let index = groups.firstIndex(where: { $0.siid == param.siid }) {
                groups[index].items.append(item)
                groups[index].hasValue = groups[index].hasValue || hasValue
            } else {
                groups.append((param.siid, [item], hasValue))
            }
        }
        return groups.map { group in
            if group.hasValue {
                return "siid\(group.siid)/" + group.items.joined(separator: ",")
            }
            return "siid\(group.siid)/piid" + group.items.joined(separator: ",")
        }.joined(separator: " ")
    }

    /// 摘要 `action` 参数，例如 `siid2/aiid1`。
    static func describe(_ params: [MiIOActionParameter]) -> String {
        guard !params.isEmpty else { return "-" }
        return params.map { "siid\($0.siid)/aiid\($0.aiid)" }.joined(separator: ",")
    }

    /// 摘要旧版 miIO 参数数组，例如 `"get_prop" "power" "bright" "ct"`。
    static func describe(_ params: [JSONValue]) -> String {
        guard !params.isEmpty else { return "-" }
        return params.map(describe).joined(separator: " ")
    }

    /// 将 JSON 值压缩为简短文本；字符串超长时截断，避免把大段内容写入诊断。
    static func describe(_ value: JSONValue) -> String {
        switch value {
        case let .bool(flag):
            return flag ? "true" : "false"
        case let .int(number):
            return String(number)
        case let .double(number):
            return String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), number)
                .replacingOccurrences(of: #"\.?0+$"#, with: "", options: .regularExpression)
        case let .string(text):
            return text.count > 16 ? "\"\(text.prefix(16))…\"" : "\"\(text)\""
        case .null:
            return "null"
        }
    }
}

/// 内存环形缓冲：保存最近 N 条 miIO 请求记录，线程安全。
nonisolated final class MiIODiagnostics: @unchecked Sendable {
    static let shared = MiIODiagnostics()

    private let lock = NSLock()
    private var entries: [MiIODiagnosticEntry] = []
    let capacity: Int

    init(capacity: Int = 80) {
        self.capacity = max(1, capacity)
    }

    func record(_ entry: MiIODiagnosticEntry) {
        lock.lock()
        defer { lock.unlock() }
        entries.append(entry)
        if entries.count > capacity {
            entries.removeFirst(entries.count - capacity)
        }
    }

    /// 按时间顺序返回当前缓冲中的记录（旧 → 新）。
    func recentEntries() -> [MiIODiagnosticEntry] {
        lock.lock()
        defer { lock.unlock() }
        return entries
    }

    func clear() {
        lock.lock()
        defer { lock.unlock() }
        entries.removeAll()
    }
}

/// 诊断报告生成与脱敏工具（纯逻辑）。
nonisolated enum MiIODiagnosticReport {
    /// 将文本中的 32 位十六进制 Token 与显式传入的密钥替换为 `<redacted>`。
    static func sanitize(_ text: String, secrets: [String] = []) -> String {
        var result = text
        for secret in secrets where secret.count >= 8 {
            result = result.replacingOccurrences(of: secret, with: "<redacted>", options: [.caseInsensitive])
        }
        guard let regex = try? NSRegularExpression(pattern: "(?i)\\b[0-9a-f]{32}\\b") else {
            return result
        }
        let range = NSRange(result.startIndex..., in: result)
        return regex.stringByReplacingMatches(in: result, options: [], range: range, withTemplate: "<redacted>")
    }

    /// 生成可直接粘贴给开发者的诊断文本。
    static func makeReport(
        generatedAt: Date = Date(),
        appVersion: String,
        systemVersion: String,
        deviceLines: [String],
        profileLines: [String],
        entries: [MiIODiagnosticEntry],
        secrets: [String] = []
    ) -> String {
        let timestampFormatter = ISO8601DateFormatter()
        timestampFormatter.formatOptions = [.withInternetDateTime]

        let clockFormatter = DateFormatter()
        clockFormatter.locale = Locale(identifier: "en_US_POSIX")
        clockFormatter.dateFormat = "HH:mm:ss"

        var lines: [String] = []
        lines.append(String(localized: "MiBar 诊断信息"))
        lines.append(String(localized: "生成时间: \(timestampFormatter.string(from: generatedAt))"))
        lines.append(String(localized: "应用版本: \(appVersion)"))
        lines.append(String(localized: "系统版本: \(systemVersion)"))
        lines.append("")
        lines.append(String(localized: "== 设备 =="))
        lines.append(contentsOf: deviceLines.isEmpty ? [String(localized: "(无)")] : deviceLines)
        lines.append("")
        lines.append(String(localized: "== 型号能力 =="))
        lines.append(contentsOf: profileLines.isEmpty ? [String(localized: "(无)")] : profileLines)
        lines.append("")
        lines.append(String(localized: "== 最近 miIO 请求（\(entries.count) 条）=="))
        if entries.isEmpty {
            lines.append(String(localized: "(暂无记录)"))
        } else {
            for entry in entries {
                let time = clockFormatter.string(from: entry.timestamp)
                lines.append("\(time) \(entry.method) \(entry.detail) · \(entry.durationMilliseconds)ms · \(entry.outcomeText)")
            }
        }
        lines.append("")
        lines.append(String(localized: "说明: 本报告仅包含局域网请求元数据与错误码，不包含设备 Token。"))
        return sanitize(lines.joined(separator: "\n"), secrets: secrets)
    }
}
