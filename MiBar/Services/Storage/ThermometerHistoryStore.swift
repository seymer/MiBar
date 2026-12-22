import Foundation
import OSLog

/// 温湿度历史采样数据持久化与缓存存储器
/// 将各设备的温湿度读数持久化存储至 ~/Library/Application Support/MiBar/History/ 供后续图表与趋势分析使用。
@MainActor
final class ThermometerHistoryStore: Sendable {
    static let shared = ThermometerHistoryStore()

    private nonisolated static let logger = Logger(subsystem: "com.mibar.app", category: "ThermometerHistoryStore")

    /// 按设备保存的写盘代数：清除历史时递增，旧的后台快照因此失效。
    /// 用锁保护，使 MainActor 的 clear/schedule 与 detached 写盘任务能安全共享。
    private final class SaveGenerationTracker: @unchecked Sendable {
        private let lock = NSLock()
        private var generations: [String: UInt64] = [:]

        func bump(for mac: String) {
            lock.lock()
            defer { lock.unlock() }
            generations[mac, default: 0] &+= 1
        }

        func current(for mac: String) -> UInt64 {
            lock.lock()
            defer { lock.unlock() }
            return generations[mac, default: 0]
        }

        /// 在同一个锁临界区内复核代数并完成写盘，避免 clear 与写盘交错导致历史复活。
        /// JSON 编码在调用方（后台任务）完成，锁内只做文件写入。
        func writeIfCurrent(for mac: String, generation: UInt64, write: () throws -> Void) rethrows -> Bool {
            lock.lock()
            defer { lock.unlock() }
            guard MiIOClient.shouldWriteHistory(
                generation: generation,
                currentByMAC: generations,
                mac: mac
            ) else { return false }
            try write()
            return true
        }
    }

    /// 最小记录节流间隔（默认 60 秒，避免高频广播导致文件膨胀）
    private let throttleInterval: TimeInterval = 60
    /// 单设备保留的最大采样点数（默认 5000 点，约可保存 1~2 个月的细粒度历史）
    private let maxRecordsPerDevice: Int = 5000
    /// 数据最大保留天数（30 天）
    private let maxRetentionDays: Double = 30

    /// 内存缓存：[NormalizedMAC: [ThermometerHistoryRecord]]
    private var memoryCache: [String: [ThermometerHistoryRecord]] = [:]
    /// 各设备最近一次入库记录的时间戳
    private var lastRecordedTime: [String: Date] = [:]
    /// 各设备正在执行的后台落盘任务（用于串行化与取消旧写入，防止乱序覆盖或删除后复活）
    private var saveTasks: [String: Task<Void, Never>] = [:]
    /// 各设备的写盘代数；clearHistory 递增后，此前调度的写入会被丢弃。
    private let saveGenerations = SaveGenerationTracker()

    /// 存储根目录
    private let historyDirectory: URL

    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        self.historyDirectory = appSupport.appendingPathComponent("MiBar/History", isDirectory: true)
        ensureDirectoryExists()
    }

    // MARK: - 写入与采样入库

    /// 记录一条设备温湿度读数（带去重、节流与增量合并逻辑）。
    func record(reading: ThermometerReading, for mac: String) {
        let cleanMAC = mac.normalizedMACAddress
        guard !cleanMAC.isEmpty else { return }
        guard reading.temperature != nil || reading.humidity != nil else { return }

        let now = Date()
        var records = getOrLoadRecords(for: cleanMAC)
        let lastTime = lastRecordedTime[cleanMAC] ?? records.last?.timestamp

        // 节流处理：若距离上一采样点小于 60 秒，则增量补全最新点的空缺指标，不新增点
        if let lastTime, now.timeIntervalSince(lastTime) < throttleInterval, !records.isEmpty {
            let lastIndex = records.count - 1
            var updated = records[lastIndex]
            var hasChange = false

            if updated.temperature == nil, let temp = reading.temperature {
                updated = ThermometerHistoryRecord(
                    id: updated.id,
                    timestamp: updated.timestamp,
                    deviceMAC: cleanMAC,
                    temperature: temp,
                    humidity: updated.humidity,
                    battery: updated.battery ?? reading.battery
                )
                hasChange = true
            }
            if updated.humidity == nil, let hum = reading.humidity {
                updated = ThermometerHistoryRecord(
                    id: updated.id,
                    timestamp: updated.timestamp,
                    deviceMAC: cleanMAC,
                    temperature: updated.temperature,
                    humidity: hum,
                    battery: updated.battery ?? reading.battery
                )
                hasChange = true
            }

            if hasChange {
                records[lastIndex] = updated
                memoryCache[cleanMAC] = records
                scheduleSave(for: cleanMAC, records: records)
            }
            return
        }

        // 新增独立采样点
        let newRecord = ThermometerHistoryRecord(
            timestamp: now,
            deviceMAC: cleanMAC,
            temperature: reading.temperature,
            humidity: reading.humidity,
            battery: reading.battery
        )

        records.append(newRecord)
        lastRecordedTime[cleanMAC] = now

        // 超量清理与过期截断
        let cutoffDate = now.addingTimeInterval(-maxRetentionDays * 86400)
        records = records.filter { $0.timestamp >= cutoffDate }
        if records.count > maxRecordsPerDevice {
            records = Array(records.suffix(maxRecordsPerDevice))
        }

        memoryCache[cleanMAC] = records
        scheduleSave(for: cleanMAC, records: records)

        Self.logger.debug("📈 [HistoryStore] 记录 [\(cleanMAC)] 历史点: Temp=\(reading.temperatureString), Hum=\(reading.humidityString), 累计点数: \(records.count)")
    }

    // MARK: - 查询接口

    /// 获取指定设备的历史记录（支持按时间范围筛选）。
    func history(for mac: String, range: HistoryTimeRange? = nil) -> [ThermometerHistoryRecord] {
        let cleanMAC = mac.normalizedMACAddress
        let allRecords = getOrLoadRecords(for: cleanMAC)

        guard let range else { return allRecords }
        let start = range.startDate
        return allRecords.filter { $0.timestamp >= start }
    }

    /// 计算指定设备在某时间范围内的极值与均值统计数据。
    func stats(for mac: String, range: HistoryTimeRange? = nil) -> ThermometerHistoryStats {
        stats(from: history(for: mac, range: range))
    }

    /// 直接基于已筛选的历史记录计算极值与均值统计，避免重复过滤。
    func stats(from records: [ThermometerHistoryRecord]) -> ThermometerHistoryStats {
        guard !records.isEmpty else { return .empty }

        var minTemp: Double?
        var maxTemp: Double?
        var sumTemp = 0.0
        var countTemp = 0

        var minHum: Double?
        var maxHum: Double?
        var sumHum = 0.0
        var countHum = 0

        for record in records {
            if let t = record.temperature {
                minTemp = minTemp.map { min($0, t) } ?? t
                maxTemp = maxTemp.map { max($0, t) } ?? t
                sumTemp += t
                countTemp += 1
            }
            if let h = record.humidity {
                minHum = minHum.map { min($0, h) } ?? h
                maxHum = maxHum.map { max($0, h) } ?? h
                sumHum += h
                countHum += 1
            }
        }

        return ThermometerHistoryStats(
            minTemperature: minTemp,
            maxTemperature: maxTemp,
            avgTemperature: countTemp > 0 ? (sumTemp / Double(countTemp)) : nil,
            minHumidity: minHum,
            maxHumidity: maxHum,
            avgHumidity: countHum > 0 ? (sumHum / Double(countHum)) : nil,
            count: records.count
        )
    }

    /// 获取某设备的最近一条历史采样点。
    func latestRecord(for mac: String) -> ThermometerHistoryRecord? {
        getOrLoadRecords(for: mac.normalizedMACAddress).last
    }

    /// 获取某设备最近一次可展示的读数。
    /// 温湿度计可能把温度、湿度、电量拆分到不同广播包，这里回看最近几条记录补全缺失字段。
    func latestReading(for mac: String) -> ThermometerReading? {
        let records = getOrLoadRecords(for: mac.normalizedMACAddress)
        guard let newest = records.last else { return nil }

        var merged = ThermometerReading(
            temperature: newest.temperature,
            humidity: newest.humidity,
            battery: newest.battery,
            timestamp: newest.timestamp
        )

        let cutoff = newest.timestamp.addingTimeInterval(-1800)
        var index = records.count - 2
        var mergedCount = 1
        while index >= 0, mergedCount < 6 {
            let record = records[index]
            guard record.timestamp >= cutoff else { break }
            let older = ThermometerReading(
                temperature: record.temperature,
                humidity: record.humidity,
                battery: record.battery,
                timestamp: record.timestamp
            )
            // 新记录的字段优先，旧记录仅用于补全缺失项
            merged = older.merged(with: merged)
            index -= 1
            mergedCount += 1
        }
        return merged
    }

    /// 清除指定设备的历史记录。
    func clearHistory(for mac: String) {
        let cleanMAC = mac.normalizedMACAddress
        saveTasks[cleanMAC]?.cancel()
        saveTasks.removeValue(forKey: cleanMAC)
        // 递增代数：已调度但仍在编码/等待的旧任务会在写盘前被识别为过期，不能重建刚删除的文件。
        saveGenerations.bump(for: cleanMAC)
        memoryCache.removeValue(forKey: cleanMAC)
        lastRecordedTime.removeValue(forKey: cleanMAC)

        let fileURL = fileURL(for: cleanMAC)
        try? FileManager.default.removeItem(at: fileURL)
        Self.logger.info("🗑️ [HistoryStore] 已清除设备 [\(cleanMAC)] 历史数据")
    }

    // MARK: - 持久化与文件 I/O

    private func getOrLoadRecords(for mac: String) -> [ThermometerHistoryRecord] {
        if let cached = memoryCache[mac] {
            return cached
        }
        let file = fileURL(for: mac)
        guard FileManager.default.fileExists(atPath: file.path) else {
            memoryCache[mac] = []
            return []
        }
        do {
            let data = try Data(contentsOf: file)
            let decoded = try JSONDecoder().decode([ThermometerHistoryRecord].self, from: data)
            memoryCache[mac] = decoded
            return decoded
        } catch {
            Self.logger.error("❌ [HistoryStore] 读取历史文件失败: \(error.localizedDescription, privacy: .public)")
            memoryCache[mac] = []
            return []
        }
    }

    private func scheduleSave(for mac: String, records: [ThermometerHistoryRecord]) {
        let file = fileURL(for: mac)
        let previousTask = saveTasks[mac]
        previousTask?.cancel()
        // 在 MainActor 上捕获当前代数；detached 任务写盘前再在同一把锁内复核。
        let generation = saveGenerations.current(for: mac)
        let generations = saveGenerations
        saveTasks[mac] = Task.detached(priority: .background) {
            await previousTask?.value
            guard !Task.isCancelled else { return }
            do {
                // 大块 JSON 编码保持在后台任务中，不占用 MainActor。
                let data = try JSONEncoder().encode(records)
                guard !Task.isCancelled else { return }
                let wrote = try generations.writeIfCurrent(for: mac, generation: generation) {
                    try data.write(to: file, options: .atomic)
                }
                if !wrote {
                    Self.logger.info("⏭️ [HistoryStore] 跳过过期保存任务 [\(mac)]：历史已被清除")
                }
            } catch {
                Self.logger.error("❌ [HistoryStore] 保存历史数据失败: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private func fileURL(for mac: String) -> URL {
        historyDirectory.appendingPathComponent("history_\(mac).json")
    }

    private func ensureDirectoryExists() {
        if !FileManager.default.fileExists(atPath: historyDirectory.path) {
            try? FileManager.default.createDirectory(at: historyDirectory, withIntermediateDirectories: true)
        }
    }
}
