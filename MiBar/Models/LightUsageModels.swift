import Foundation

/// 单日台灯使用统计（近似值，基于后台状态采样累计）。
nonisolated struct LightUsageDay: Codable, Sendable, Equatable, Identifiable {
    /// 本地日期键，格式 yyyy-MM-dd。
    let date: String
    var onSeconds: Double
    var modeSeconds: [String: Double]

    var id: String { date }

    init(date: String, onSeconds: Double = 0, modeSeconds: [String: Double] = [:]) {
        self.date = date
        self.onSeconds = onSeconds
        self.modeSeconds = modeSeconds
    }
}

/// 纯逻辑累计器：相邻两次状态采样间隔不超过 `maxSampleGap` 时，按上一次采样状态累计开灯时长与模式时长。
/// 间隔过长（休眠、退出、长时间离线）不计入，避免虚假时长。
nonisolated struct LightUsageTracker: Codable, Sendable, Equatable {
    /// 单次采样最多累计的秒数（后台同步约 5 秒一次）。
    static let maxSampleGap: TimeInterval = 15
    /// 本地保留天数。
    static let retentionDays = 90

    private(set) var days: [String: LightUsageDay] = [:]
    private var lastSampleAt: Date?
    private var lastSampleWasOn = false
    private var lastSampleModeTitle: String?
    private var lastSampleDayKey: String?

    init() {}

    /// 记录一次状态采样。
    mutating func record(isOn: Bool, modeTitle: String?, at date: Date, calendar: Calendar = .current) {
        let dayKey = Self.dayKey(for: date, calendar: calendar)
        if let lastSampleAt {
            let delta = date.timeIntervalSince(lastSampleAt)
            if delta > 0, delta <= Self.maxSampleGap, lastSampleWasOn, let previousDayKey = lastSampleDayKey {
                var day = days[previousDayKey] ?? LightUsageDay(date: previousDayKey)
                day.onSeconds += delta
                let title = lastSampleModeTitle ?? String(localized: "未知模式")
                day.modeSeconds[title, default: 0] += delta
                days[previousDayKey] = day
            }
        }
        lastSampleAt = date
        lastSampleWasOn = isOn
        lastSampleModeTitle = isOn ? (modeTitle ?? String(localized: "未知模式")) : nil
        lastSampleDayKey = dayKey
        prune(around: date, calendar: calendar)
    }

    /// 指定日期的统计。
    func day(for date: Date, calendar: Calendar = .current) -> LightUsageDay? {
        days[Self.dayKey(for: date, calendar: calendar)]
    }

    /// 截至指定日期最近 N 天的统计，按日期从新到旧排列（缺失日期补空记录）。
    func recentDays(_ count: Int, endingAt now: Date = Date(), calendar: Calendar = .current) -> [LightUsageDay] {
        guard count > 0 else { return [] }
        var result: [LightUsageDay] = []
        for offset in 0..<count {
            guard let date = calendar.date(byAdding: .day, value: -offset, to: now) else { continue }
            let key = Self.dayKey(for: date, calendar: calendar)
            result.append(days[key] ?? LightUsageDay(date: key))
        }
        return result
    }

    /// 汇总开灯总时长（秒）。
    static func totalOnSeconds(in days: [LightUsageDay]) -> Double {
        days.reduce(0) { $0 + $1.onSeconds }
    }

    /// 汇总最常用的灯光模式（按时长降序，时长相同时按名称升序保证确定性）。
    static func favoriteMode(in days: [LightUsageDay]) -> (title: String, seconds: Double)? {
        var totals: [String: Double] = [:]
        for day in days {
            for (title, seconds) in day.modeSeconds {
                totals[title, default: 0] += seconds
            }
        }
        return totals
            .filter { $0.value > 0 }
            .sorted { lhs, rhs in
                if lhs.value != rhs.value { return lhs.value > rhs.value }
                return lhs.key < rhs.key
            }
            .first
            .map { (title: $0.key, seconds: $0.value) }
    }

    /// 将日期格式化为本地 yyyy-MM-dd 键。
    static func dayKey(for date: Date, calendar: Calendar = .current) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return String(
            format: "%04d-%02d-%02d",
            locale: Locale(identifier: "en_US_POSIX"),
            components.year ?? 0,
            components.month ?? 0,
            components.day ?? 0
        )
    }

    /// 清理超过保留期的旧记录（按日期键字典序比较）。
    private mutating func prune(around date: Date, calendar: Calendar) {
        guard let cutoffDate = calendar.date(byAdding: .day, value: -(Self.retentionDays - 1), to: date) else { return }
        let cutoffKey = Self.dayKey(for: cutoffDate, calendar: calendar)
        days = days.filter { $0.key >= cutoffKey }
    }
}

/// 使用统计文案格式化。
nonisolated enum LightUsageFormat {
    /// 将秒数格式化为“X 小时 Y 分钟”/“Y 分钟”，不足 1 分钟显示“<1 分钟”。
    static func durationText(seconds: Double) -> String {
        guard seconds > 0 else { return String(localized: "0 分钟") }
        let totalMinutes = Int(seconds / 60)
        if totalMinutes <= 0 {
            return String(localized: "<1 分钟")
        }
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60
        if hours > 0 {
            return minutes > 0 ? String(localized: "\(hours) 小时 \(minutes) 分钟") : String(localized: "\(hours) 小时")
        }
        return String(localized: "\(minutes) 分钟")
    }
}
