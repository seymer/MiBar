import Foundation
import CoreBluetooth
import OSLog
import SwiftUI

/// 统一管理米家温湿度计多设备状态、蓝牙监听生命周期与配置的 Store。
@Observable
@MainActor
final class ThermometerStore {
    private static let logger = Logger(subsystem: "com.extrastu.mibar", category: "ThermometerStore")

    var configuration: ThermometerConfiguration = ThermometerConfiguration()
    var readings: [String: ThermometerReading] = [:] // key: normalizedMAC
    var reading: ThermometerReading? // 主设备读数（兼容单设备引用）

    var isScanning: Bool = false
    var bluetoothState: CBManagerState = .unknown
    var statusText: String = String(localized: "未配置")

    // 扫描雷达与云端设备池
    var discoveredBLEDevices: [DiscoveredBLEDevice] = []
    var cachedCloudThermometers: [CloudThermometerRecord] = []

    // 编辑状态
    var isEditingConfiguration: Bool = false
    var editingDeviceID: String? = nil // 若为 nil 则表示添加新设备
    var draftMAC: String = ""
    var draftBindKey: String = ""
    var draftName: String = ""
    var draftModelType: ThermometerModelType = .v3Mini

    /// 附近检测到的活跃温湿度计（用于辅助用户确认 MAC）
    var nearbyDetectedMAC: String?
    var nearbyDetectedName: String?
    var nearbyDetectedRSSI: Int?

    private let bluetoothService = BluetoothThermometerService()
    private var isStarted = false
    /// 本次会话内真正收到过 BLE 广播的设备，用于区分实时在线与历史缓存读数。
    private var sessionLiveMACs: Set<String> = []
    let historyStore: ThermometerHistoryStore
    /// 历史数据版本号；图表用它作为派生状态缓存的失效键，避免 body 里反复过滤 5000 条记录。
    private(set) var historyRevision = 0

    init(historyStore: ThermometerHistoryStore? = nil) {
        self.historyStore = historyStore ?? .shared
        self.configuration = LocalConfigStore.readThermometerConfig()
        self.cachedCloudThermometers = LocalConfigStore.readCachedCloudThermometers()
        restoreCachedReadings()
        syncDraftWithPrimary()
    }

    /// 快捷访问已配置的设备列表
    var devices: [ThermometerDevice] {
        configuration.devices
    }

    /// 当前的主设备
    var primaryDevice: ThermometerDevice? {
        configuration.primaryDevice
    }

    /// 获取特定设备的读数
    func reading(for device: ThermometerDevice) -> ThermometerReading? {
        readings[device.normalizedMAC]
    }

    /// 从历史缓存恢复各设备最近一次读数，避免重启后长时间空白显示“等待广播”。
    /// 即使 BindKey 暂时缺失（例如钥匙串访问失败），只要 MAC 有效也恢复缓存读数用于展示。
    private func restoreCachedReadings() {
        for device in configuration.devices where device.normalizedMAC.count == 12 {
            restoreCachedReadingIfNeeded(for: device)
        }
    }

    /// 若该设备内存中尚无读数，则从历史记录补全缓存值。
    private func restoreCachedReadingIfNeeded(for device: ThermometerDevice) {
        let mac = device.normalizedMAC
        guard readings[mac] == nil, let cached = historyStore.latestReading(for: mac) else { return }
        readings[mac] = cached
        refreshPrimaryReading()
        Self.logger.info("💾 [ThermometerStore] 已恢复缓存读数 [MAC: \(mac, privacy: .public)]: \(cached.temperatureString), \(cached.humidityString), 更新时间=\(cached.timestamp, privacy: .public)")
    }

    /// 始终用主设备对应的读数刷新兼容标量，避免副机数据覆盖主设备展示。
    private func refreshPrimaryReading() {
        reading = primaryDevice.flatMap { readings[$0.normalizedMAC] }
    }

    /// 启动温湿度计蓝牙监听与状态监听。
    func start() {
        guard !isStarted else { return }
        isStarted = true

        Self.logger.info("🚀 [ThermometerStore] 启动温湿度计服务，当前有效设备数: \(self.configuration.devices.count, privacy: .public)")

        bluetoothService.onDeviceReadingUpdated = { [weak self] mac, newReading in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let current = self.readings[mac]
                let merged = (current ?? ThermometerReading()).merged(with: newReading)
                self.readings[mac] = merged
                self.sessionLiveMACs.insert(mac)
                self.refreshPrimaryReading()
                self.updateStatusText()
                self.historyStore.record(reading: merged, for: mac)
                self.historyRevision += 1
                Self.logger.info("📊 [ThermometerStore] 收到 [MAC: \(mac, privacy: .public)] 读数: \(merged.temperatureString), \(merged.humidityString), 电量=\(merged.battery.map { "\($0)%" } ?? "无")")
            }
        }

        bluetoothService.onStateChanged = { [weak self] state, scanning in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.bluetoothState = state
                self.isScanning = scanning
                self.updateStatusText()
                Self.logger.info("📶 [ThermometerStore] 蓝牙状态更新: state=\(state.rawValue, privacy: .public), 正在扫描=\(scanning, privacy: .public)")
            }
        }

        bluetoothService.onNearbyDeviceDetected = { [weak self] mac, name, rssi in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if rssi > -70 {
                    self.nearbyDetectedMAC = mac
                    self.nearbyDetectedName = name
                    self.nearbyDetectedRSSI = rssi
                }
            }
        }

        bluetoothService.onDiscoveredDevicesUpdated = { [weak self] list in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.discoveredBLEDevices = list
            }
        }

        bluetoothService.start()
        // 即使尚未配置设备也启动扫描，保证「附近发现的新设备」雷达可用。
        bluetoothService.updateConfiguration(configuration)
        updateStatusText()
    }

    // MARK: - 扫描添加核心逻辑 (Scan-to-Add)

    /// 检查某个 MAC 地址是否在云端已获取到对应 BindKey。
    func matchCloudRecord(for mac: String) -> CloudThermometerRecord? {
        let clean = mac.normalizedMACAddress
        return cachedCloudThermometers.first { $0.normalizedMAC == clean }
    }

    /// 从蓝牙扫描雷达直接一键添加设备。
    func addFromDiscoveredBLE(_ bleDev: DiscoveredBLEDevice) {
        let cleanMAC = bleDev.mac
        let cloudRec = matchCloudRecord(for: cleanMAC)
        let bindKey = cloudRec?.bindKey ?? ""
        let name = (cloudRec?.name.isEmpty == false ? cloudRec?.name : nil) ?? bleDev.modelType.rawValue

        var updated = configuration.devices
        let existingIdx = updated.firstIndex(where: { $0.normalizedMAC == cleanMAC })
        let isPrimary = existingIdx.map { updated[$0].isPrimary } ?? updated.isEmpty
        let newDev = ThermometerDevice(
            name: name,
            mac: cleanMAC,
            bindKey: bindKey,
            modelType: bleDev.modelType,
            isPrimary: isPrimary
        )

        if let idx = existingIdx {
            updated[idx] = newDev
        } else {
            updated.append(newDev)
        }

        configuration.devices = updated
        LocalConfigStore.saveThermometerConfig(configuration)
        bluetoothService.updateConfiguration(configuration)
        if let added = configuration.devices.first(where: { $0.normalizedMAC == cleanMAC }) {
            restoreCachedReadingIfNeeded(for: added)
        }

        if bindKey.isEmpty {
            // 云端未匹配到密钥，引导到编辑页快速输入或扫码
            beginEditing(device: newDev)
        } else {
            isEditingConfiguration = false
            editingDeviceID = nil
        }
        updateStatusText()
        Self.logger.info("✨ [ThermometerStore] 从扫描雷达添加设备: \(name) [\(cleanMAC)], 密钥是否已就绪: \(!bindKey.isEmpty)")
    }

    /// 从云端设备列表直接添加设备。
    func addFromCloudRecord(_ record: CloudThermometerRecord) {
        let cleanMAC = record.normalizedMAC
        var updated = configuration.devices
        let existingIdx = updated.firstIndex(where: { $0.normalizedMAC == cleanMAC })
        let isPrimary = existingIdx.map { updated[$0].isPrimary } ?? updated.isEmpty
        let newDev = ThermometerDevice(
            name: record.name,
            mac: cleanMAC,
            bindKey: record.bindKey,
            modelType: record.modelType,
            isPrimary: isPrimary
        )

        if let idx = existingIdx {
            updated[idx] = newDev
        } else {
            updated.append(newDev)
        }

        configuration.devices = updated
        LocalConfigStore.saveThermometerConfig(configuration)
        bluetoothService.updateConfiguration(configuration)
        if let added = configuration.devices.first(where: { $0.normalizedMAC == cleanMAC }) {
            restoreCachedReadingIfNeeded(for: added)
        }
        isEditingConfiguration = false
        editingDeviceID = nil
        updateStatusText()
        Self.logger.info("✨ [ThermometerStore] 从云端同步列表直接添加: \(record.name) [\(cleanMAC)]")
    }

    /// 更新云端扫码提取的所有温湿度计凭据。
    func updateCloudThermometers(_ records: [CloudThermometerRecord]) {
        self.cachedCloudThermometers = records
        LocalConfigStore.saveCachedCloudThermometers(records)

        // 自动用提取到的 BindKey 补齐本地已添加但无密钥的设备
        var hasChanges = false
        var updated = configuration.devices
        for idx in updated.indices {
            if updated[idx].bindKey.isEmpty,
               let match = records.first(where: { $0.normalizedMAC == updated[idx].normalizedMAC }) {
                updated[idx].bindKey = match.bindKey
                if updated[idx].name == updated[idx].modelType.rawValue && !match.name.isEmpty {
                    updated[idx].name = match.name
                }
                hasChanges = true
            }
        }
        if hasChanges {
            configuration.devices = updated
            LocalConfigStore.saveThermometerConfig(configuration)
            bluetoothService.updateConfiguration(configuration)
        }
    }

    /// 兼容旧版单一设备导入
    func importFromCloud(device: XiaomiCloudDevice, bindKey: String) {
        let rec = CloudThermometerRecord(
            did: device.did,
            name: device.name,
            model: device.model,
            mac: device.mac,
            bindKey: bindKey
        )
        var list = cachedCloudThermometers
        if let idx = list.firstIndex(where: { $0.did == rec.did }) {
            list[idx] = rec
        } else {
            list.append(rec)
        }
        updateCloudThermometers(list)
        addFromCloudRecord(rec)
    }

    // MARK: - 设备管理

    /// 设为主显示设备。
    func setPrimaryDevice(mac: String) {
        let clean = mac.normalizedMACAddress
        for idx in configuration.devices.indices {
            configuration.devices[idx].isPrimary = (configuration.devices[idx].normalizedMAC == clean)
        }
        LocalConfigStore.saveThermometerConfig(configuration)
        reading = readings[clean]
        Self.logger.info("⭐️ [ThermometerStore] 设为主设备: \(clean, privacy: .public)")
    }

    /// 删除指定设备。
    func deleteDevice(mac: String) {
        let clean = mac.normalizedMACAddress
        configuration.devices.removeAll { $0.normalizedMAC == clean }
        readings.removeValue(forKey: clean)
        sessionLiveMACs.remove(clean)
        historyStore.clearHistory(for: clean)
        historyRevision += 1
        LocalConfigStore.deleteThermometerBindKey(for: clean)

        if configuration.primaryDevice == nil, let first = configuration.devices.first {
            setPrimaryDevice(mac: first.normalizedMAC)
        } else if configuration.devices.isEmpty {
            reading = nil
        }

        LocalConfigStore.saveThermometerConfig(configuration)
        bluetoothService.updateConfiguration(configuration)
        updateStatusText()
        Self.logger.info("🗑️ [ThermometerStore] 已删除设备与历史数据: \(clean, privacy: .public)")
    }

    /// 获取指定设备的历史记录
    func history(for mac: String, range: HistoryTimeRange? = nil) -> [ThermometerHistoryRecord] {
        historyStore.history(for: mac, range: range)
    }

    /// 获取指定设备的历史极值与均值统计
    func historyStats(for mac: String, range: HistoryTimeRange? = nil) -> ThermometerHistoryStats {
        historyStore.stats(for: mac, range: range)
    }

    /// 基于已筛选的历史记录计算极值与均值统计
    func historyStats(from records: [ThermometerHistoryRecord]) -> ThermometerHistoryStats {
        historyStore.stats(from: records)
    }

    /// 保存用户手动配置或修改的温湿度计信息。返回是否保存成功。
    @discardableResult
    func saveDraftConfiguration() -> Bool {
        let cleanMAC = draftMAC.normalizedMACAddress
        let cleanKey = draftBindKey.normalizedHexKey
        guard cleanMAC.count == 12 else {
            Self.logger.warning("⚠️ [ThermometerStore] 保存失败：MAC 地址长度无效 (\(cleanMAC.count))")
            return false
        }
        let trimmedName = draftName.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = trimmedName.isEmpty ? draftModelType.rawValue : trimmedName

        var updatedDevices = configuration.devices

        if let editingID = editingDeviceID, let idx = updatedDevices.firstIndex(where: { $0.normalizedMAC == editingID }) {
            updatedDevices[idx].name = name
            updatedDevices[idx].mac = cleanMAC
            updatedDevices[idx].bindKey = cleanKey
            updatedDevices[idx].modelType = draftModelType
            if editingID != cleanMAC {
                LocalConfigStore.deleteThermometerBindKey(for: editingID)
                if let existingReading = readings.removeValue(forKey: editingID) {
                    readings[cleanMAC] = existingReading
                }
            }
            if cleanKey.isEmpty {
                LocalConfigStore.deleteThermometerBindKey(for: cleanMAC)
            }
        } else {
            let existingIdx = updatedDevices.firstIndex(where: { $0.normalizedMAC == cleanMAC })
            let isPrimary = existingIdx.map { updatedDevices[$0].isPrimary } ?? updatedDevices.isEmpty
            let newDev = ThermometerDevice(
                name: name,
                mac: cleanMAC,
                bindKey: cleanKey,
                modelType: draftModelType,
                isPrimary: isPrimary
            )
            if let existingIdx {
                updatedDevices[existingIdx] = newDev
            } else {
                updatedDevices.append(newDev)
            }
        }

        configuration.devices = updatedDevices
        let persisted = LocalConfigStore.saveThermometerConfig(configuration)
        bluetoothService.updateConfiguration(configuration)

        if persisted {
            isEditingConfiguration = false
            editingDeviceID = nil
        }
        refreshPrimaryReading()
        updateStatusText()

        Self.logger.info("💾 [ThermometerStore] 已保存温湿度计: MAC=\(cleanMAC, privacy: .public), 当前设备总数=\(self.configuration.devices.count), 密钥落盘=\(persisted, privacy: .public)")
        return persisted
    }

    /// 开始添加新设备（切换至扫描/添加视图）。
    func beginAddingNewDevice() {
        editingDeviceID = nil
        draftMAC = ""
        draftBindKey = ""
        draftName = ""
        draftModelType = .v3Mini
        isEditingConfiguration = true
    }

    /// 开始编辑已有设备。
    func beginEditing(device: ThermometerDevice) {
        editingDeviceID = device.normalizedMAC
        draftMAC = device.formattedMAC
        draftBindKey = device.bindKey
        draftName = device.name
        draftModelType = device.modelType
        isEditingConfiguration = true
    }

    func beginEditing() {
        if let primary = primaryDevice {
            beginEditing(device: primary)
        } else {
            beginAddingNewDevice()
        }
    }

    /// 清空所有温湿度计配置。
    func clearConfiguration() {
        configuration = ThermometerConfiguration()
        readings.removeAll()
        sessionLiveMACs.removeAll()
        reading = nil
        draftMAC = ""
        draftBindKey = ""
        draftName = ""
        editingDeviceID = nil

        LocalConfigStore.deleteThermometerConfig()
        bluetoothService.updateConfiguration(configuration)
        updateStatusText()

        Self.logger.info("🗑️ [ThermometerStore] 已清除全部温湿度计配置")
    }

    /// 取消编辑。
    func cancelEditing() {
        isEditingConfiguration = false
        editingDeviceID = nil
    }

    /// 从系统剪贴板一键粘贴 MAC 地址并清洗。
    func pasteMACFromClipboard() {
        if let string = NSPasteboard.general.string(forType: .string) {
            draftMAC = string.trimmingCharacters(in: .whitespacesAndNewlines)
            Self.logger.debug("📋 [ThermometerStore] 从剪贴板粘贴 MAC")
        }
    }

    /// 从系统剪贴板一键粘贴 BindKey。
    func pasteBindKeyFromClipboard() {
        if let string = NSPasteboard.general.string(forType: .string) {
            draftBindKey = string.trimmingCharacters(in: .whitespacesAndNewlines)
            Self.logger.debug("📋 [ThermometerStore] 从剪贴板粘贴 BindKey")
        }
    }

    /// 格式化附近检测到的设备 MAC 地址。
    var formattedNearbyMAC: String {
        nearbyDetectedMAC?.formattedMACAddress ?? ""
    }

    /// 一键将检测到的附近设备 MAC 应用到当前草稿。
    func useDetectedNearbyMAC() {
        guard !formattedNearbyMAC.isEmpty else { return }
        draftMAC = formattedNearbyMAC
        if let detectedName = nearbyDetectedName, !detectedName.isEmpty {
            draftModelType = ThermometerModelType.from(modelString: detectedName)
            if draftName.isEmpty {
                draftName = draftModelType.rawValue
            }
        }
        isEditingConfiguration = true
        Self.logger.info("🎯 [ThermometerStore] 已一键填入附近检测到的 MAC: \(self.formattedNearbyMAC, privacy: .public)")
    }

    /// 重新启动蓝牙监听以刷新数据。
    func restartScanning() {
        Self.logger.info("🔄 [ThermometerStore] 手动触发重新扫描")
        bluetoothService.restartScanning()
        if configuration.isValid {
            bluetoothService.updateConfiguration(configuration)
        }
        updateStatusText()
    }

    private func syncDraftWithPrimary() {
        if let primary = primaryDevice {
            draftMAC = primary.formattedMAC
            draftBindKey = primary.bindKey
            draftName = primary.name
            draftModelType = primary.modelType
        }
    }

    /// 尚未收到读数时，根据蓝牙状态给出准确的等待提示。
    var waitingBroadcastText: String {
        switch bluetoothState {
        case .poweredOn:
            return isScanning ? String(localized: "等待广播数据…") : String(localized: "正在启动蓝牙监听…")
        case .poweredOff:
            return String(localized: "蓝牙已关闭")
        case .unauthorized:
            return String(localized: "未授权蓝牙")
        case .unsupported:
            return String(localized: "不支持低功耗蓝牙")
        case .resetting:
            return String(localized: "蓝牙重置中…")
        case .unknown:
            return String(localized: "等待蓝牙就绪…")
        @unknown default:
            return String(localized: "蓝牙状态未知")
        }
    }

    /// 等待蓝牙广播时的悬浮说明与可操作指引。
    var waitingBroadcastHelp: String {
        switch bluetoothState {
        case .poweredOn:
            if isScanning {
                return String(localized: "米家温湿度计通过蓝牙广播上报读数，通常每 2–5 分钟一次；若长时间无数据，请确认米家 App 未占用该设备连接，或点击“重新扫描”。")
            }
            return String(localized: "正在启动蓝牙广播监听，请稍候。")
        case .poweredOff:
            return String(localized: "请在 macOS 控制中心或系统设置中开启蓝牙。")
        case .unauthorized:
            return String(localized: "请在「系统设置」→「隐私与安全性」→「蓝牙」中允许 MiBar 访问蓝牙，然后重新启动 MiBar。")
        case .unsupported:
            return String(localized: "此 Mac 不支持低功耗蓝牙（BLE），无法接收温湿度计的蓝牙广播。")
        case .resetting:
            return String(localized: "系统蓝牙正在重置，请稍候。")
        case .unknown:
            return String(localized: "正在等待系统蓝牙就绪；若系统弹出蓝牙权限请求，请点击“允许”。")
        @unknown default:
            return String(localized: "请检查 macOS 蓝牙状态后重试。")
        }
    }

    private func updateStatusText() {
        guard configuration.isValid else {
            statusText = String(localized: "未配置")
            return
        }

        switch bluetoothState {
        case .poweredOff:
            statusText = String(localized: "蓝牙已关闭")
        case .unauthorized:
            statusText = String(localized: "蓝牙权限未授予")
        case .unsupported:
            statusText = String(localized: "设备不支持蓝牙")
        case .poweredOn:
            guard isScanning else {
                statusText = String(localized: "正在启动蓝牙监听…")
                return
            }
            let configuredMACs = Set(configuration.devices.filter(\.isValid).map(\.normalizedMAC))
            let configuredReadings = readings.filter { configuredMACs.contains($0.key) }
            if configuredReadings.isEmpty {
                statusText = String(localized: "等待温湿度计广播…")
            } else {
                let now = Date()
                let onlineCount = configuredReadings.filter {
                    sessionLiveMACs.contains($0.key) && now.timeIntervalSince($0.value.timestamp) < 900
                }.count
                if onlineCount > 0 {
                    statusText = String(localized: "已连接（\(onlineCount) 台在线）")
                } else {
                    statusText = String(localized: "显示上次读数，等待新广播…")
                }
            }
        default:
            statusText = String(localized: "蓝牙初始化中…")
        }
    }
}
