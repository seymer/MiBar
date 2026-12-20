import Foundation
import Observation

/// 台灯使用统计存储：基于后台状态同步采样累计每日开灯时长与模式时长，节流落盘。
@MainActor
@Observable
final class LightUsageStore {
    static let shared = LightUsageStore()

    private(set) var tracker: LightUsageTracker
    private let fileURL: URL
    private let saveInterval: TimeInterval = 20
    private var lastSaveAt = Date.distantPast
    private var hasPendingChanges = false

    init(directory: URL? = nil) {
        let baseDirectory = directory ?? FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first!
            .appendingPathComponent("MiBar", isDirectory: true)
        try? FileManager.default.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
        self.fileURL = baseDirectory.appendingPathComponent("light-usage.json")
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode(LightUsageTracker.self, from: data) {
            self.tracker = decoded
        } else {
            self.tracker = LightUsageTracker()
        }
    }

    /// 记录一次状态采样（约每 5 秒一次）。
    func recordSample(isOn: Bool, modeTitle: String?, at date: Date = Date()) {
        tracker.record(isOn: isOn, modeTitle: modeTitle, at: date)
        hasPendingChanges = true
        if date.timeIntervalSince(lastSaveAt) >= saveInterval {
            save()
        }
    }

    /// 立即落盘（应用退出前调用）。
    func flush() {
        guard hasPendingChanges else { return }
        save()
    }

    private func save() {
        do {
            let data = try JSONEncoder().encode(tracker)
            try data.write(to: fileURL, options: .atomic)
            lastSaveAt = Date()
            hasPendingChanges = false
        } catch {
            // 统计落盘失败不影响台灯控制主流程
        }
    }
}
