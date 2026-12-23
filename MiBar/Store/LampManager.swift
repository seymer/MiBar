import Foundation
import Observation
import os.log

private nonisolated let managerLogger = Logger(subsystem: "com.lujinping.MiBar", category: "LampManager")

/// 分组命令执行状态，供主面板统一状态胶囊展示。
nonisolated struct LampGroupCommandActivity: Equatable, Sendable {
    let id: UUID
    let groupID: UUID
    let groupName: String
    let command: LampGroupCommand
    var total: Int
    var completed: Int
    var succeeded: Int
    var failed: Int
    var skipped: Int
}

/// 多台灯管理器：持有全部单灯控制器、分组与选中状态，负责持久化、迁移与分组命令下发。
@MainActor
@Observable
final class LampManager {
    /// 米家扫码登录状态（供添加台灯/温湿度计共用）。
    let cloudImport = CloudImportStore()

    /// 本地专注模式（专注/休息计时与灯光联动）。
    let focusMode = FocusModeStore()

    private(set) var collection: LampCollection
    private(set) var lamps: [LightStore]

    private var defaultGroupName: String {
        String(localized: "全部台灯")
    }

    var selectedLampID: UUID? {
        collection.selectedLampID
    }

    var selectedLamp: LightStore? {
        guard let selectedLampID else { return lamps.first }
        return lamps.first(where: { $0.lampID == selectedLampID }) ?? lamps.first
    }

    var groups: [LampGroup] {
        collection.groups
    }

    var hasAnyConfiguredLamp: Bool {
        lamps.contains(where: { $0.isConfigured })
    }

    /// 当前正在执行的分组命令（用于主面板状态胶囊；无执行时为 nil）。
    private(set) var groupCommandActivity: LampGroupCommandActivity?

    init() {
        let groupName = String(localized: "全部台灯")
        var loaded: LampCollection
        if let stored = LocalConfigStore.readLampCollection() {
            loaded = stored
        } else {
            // 旧版单台灯配置自动迁移为默认台灯 +「全部台灯」分组。
            let legacyHost = UserDefaults.standard.string(forKey: "deviceHost") ?? ""
            let legacyToken = LocalConfigStore.readToken() ?? ""
            let legacyModel = LocalConfigStore.readDeviceModel()
            if let migrated = LampCollection.migratingLegacy(
                host: legacyHost,
                token: legacyToken,
                model: legacyModel,
                defaultGroupName: groupName
            ) {
                if let lamp = migrated.lamps.first {
                    LocalConfigStore.saveToken(legacyToken, for: lamp.id)
                }
                LocalConfigStore.saveLampCollection(migrated)
                LocalConfigStore.deleteLegacyDeviceConfig()
                loaded = migrated
                managerLogger.info("🔁 [LampManager] 已将旧版单台灯配置迁移为多台灯集合")
            } else {
                loaded = LampCollection()
            }
        }
        loaded.ensureValidSelection()
        if loaded.normalizeGroups(defaultGroupName: groupName) {
            LocalConfigStore.saveLampCollection(loaded)
            managerLogger.info("🧹 [LampManager] 已清理失效或重复的分组")
        }
        collection = loaded
        lamps = loaded.lamps.map { config in
            LightStore(lamp: config, token: LocalConfigStore.readToken(for: config.id) ?? "")
        }
        for store in lamps {
            wire(store)
        }
        focusMode.attach(manager: self)
    }

    private func wire(_ store: LightStore) {
        store.onPersist = { [weak self] config, token in
            self?.handlePersist(config, token)
        }
    }

    private func handlePersist(_ config: LampConfiguration, _ token: String) {
        if let index = collection.lamps.firstIndex(where: { $0.id == config.id }) {
            collection.lamps[index] = config
        } else {
            collection.lamps.append(config)
        }
        if LampValidation.isValidToken(token) {
            LocalConfigStore.saveToken(token, for: config.id)
        } else {
            LocalConfigStore.deleteToken(for: config.id)
        }
        persistCollection()
    }

    private func persistCollection() {
        LocalConfigStore.saveLampCollection(collection)
    }

    // MARK: - 生命周期

    /// 启动全部台灯控制器（初次刷新 + 后台同步）。
    func start() async {
        for lamp in lamps {
            await lamp.start()
        }
    }

    /// 停止全部后台同步（应用退出时调用）。
    func stop() {
        for lamp in lamps {
            lamp.stopBackgroundSync()
        }
    }

    /// 面板打开或系统唤醒时按节流间隔刷新全部台灯。
    func refreshAllIfNeeded(minInterval: TimeInterval = 3) async {
        for lamp in lamps {
            await lamp.refreshIfNeeded(minInterval: minInterval, silent: true)
        }
    }

    // MARK: - 台灯管理

    func selectLamp(_ id: UUID?) {
        guard let id, lamps.contains(where: { $0.lampID == id }) else { return }
        guard collection.selectedLampID != id else { return }
        collection.selectedLampID = id
        persistCollection()
        if let store = selectedLamp {
            Task { await store.refreshIfNeeded(silent: true) }
        }
    }

    /// 手动添加台灯：校验 IP/Token，保存配置与独立 Token，并立即连接。
    @discardableResult
    func addLamp(
        name: String = "",
        host rawHost: String,
        token rawToken: String,
        model: String = "",
        did: String? = nil
    ) async -> LightStore? {
        let host = rawHost.trimmingCharacters(in: .whitespacesAndNewlines)
        let token = rawToken.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard LampValidation.isValidHost(host), LampValidation.isValidToken(token) else { return nil }
        if let existing = lamps.first(where: { $0.host == host && $0.isConfigured }) {
            selectLamp(existing.lampID)
            return existing
        }
        let config = LampConfiguration(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            host: host,
            model: model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
            did: did
        )
        guard LocalConfigStore.saveToken(token, for: config.id) else { return nil }
        var updated = collection
        updated.addLamp(config, defaultGroupName: defaultGroupName)
        updated.selectedLampID = config.id
        collection = updated
        persistCollection()

        let store = LightStore(lamp: config, token: token)
        wire(store)
        lamps.append(store)
        await store.start()
        return store
    }

    /// 从米家扫码结果导入台灯；IP 为空时先保存 Token 供用户补全。
    @discardableResult
    func addLampFromCloud(_ device: XiaomiCloudDevice) async -> LightStore? {
        let host = device.localIP.trimmingCharacters(in: .whitespacesAndNewlines)
        let token = device.token.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard LampValidation.isValidToken(token) else {
            cloudImport.cloudLoginStatus = String(localized: "云端返回的 Token 无效，请改用其他添加方式")
            return nil
        }
        if LampValidation.isValidHost(host) {
            if let existing = lamps.first(where: { $0.host == host }) {
                if existing.isConfigured {
                    selectLamp(existing.lampID)
                    cloudImport.cloudLoginStatus = String(localized: "已添加 \(device.name)")
                    return existing
                }
                // 同 IP 存在未配置完成的草稿：复用该记录并补全 Token / 型号 / 名称，而不是误报已添加。
                do {
                    try existing.applyConfiguration(host: host, token: token, model: device.model, dismissConfiguration: false)
                    if !device.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        existing.updateName(device.name)
                    }
                    if !device.did.isEmpty {
                        existing.did = device.did
                    }
                    await existing.refresh(silent: true)
                    selectLamp(existing.lampID)
                    cloudImport.cloudLoginStatus = String(localized: "已添加 \(device.name)")
                    return existing
                } catch {
                    cloudImport.cloudLoginStatus = String(localized: "添加失败：无法保存 Token")
                    return nil
                }
            }
            let store = await addLamp(
                name: device.name,
                host: host,
                token: token,
                model: device.model,
                did: device.did
            )
            cloudImport.cloudLoginStatus = store != nil
                ? String(localized: "已添加 \(device.name)")
                : String(localized: "添加失败：无法保存 Token")
            return store
        }

        let config = LampConfiguration(name: device.name, host: "", model: device.model, did: device.did)
        guard LocalConfigStore.saveToken(token, for: config.id) else {
            cloudImport.cloudLoginStatus = String(localized: "导入失败：无法保存 Token")
            return nil
        }
        var updated = collection
        updated.addLamp(config, defaultGroupName: defaultGroupName)
        updated.selectedLampID = config.id
        collection = updated
        persistCollection()
        let store = LightStore(lamp: config, token: token)
        wire(store)
        lamps.append(store)
        await store.start()
        cloudImport.cloudLoginStatus = String(localized: "已导入 \(device.name) 的 Token，请在台灯设置中补全 IP 后保存")
        return store
    }

    /// 移除台灯及其独立 Token，并从所有分组中剔除。
    func removeLamp(id: UUID) {
        guard let index = lamps.firstIndex(where: { $0.lampID == id }) else { return }
        focusMode.handleLampRemoved(id)
        let store = lamps.remove(at: index)
        store.stopBackgroundSync()
        store.removeLightDevice()
        store.onPersist = nil
        LocalConfigStore.deleteToken(for: id)
        var updated = collection
        updated.removeLamp(id: id)
        updated.ensureValidSelection()
        collection = updated
        persistCollection()
        managerLogger.info("🗑️ [LampManager] 已移除台灯 \\(id.uuidString, privacy: .public)")
    }

    func renameLamp(id: UUID, name: String) {
        guard let store = lamps.first(where: { $0.lampID == id }) else { return }
        store.updateName(name)
    }

    func setSelectedLampName(_ name: String) {
        selectedLamp?.updateName(name)
    }

    // MARK: - 分组管理

    @discardableResult
    func addGroup(name: String, lampIDs: [UUID] = []) -> LampGroup? {
        var updated = collection
        guard let group = updated.addGroup(name: name, lampIDs: lampIDs) else { return nil }
        collection = updated
        persistCollection()
        return group
    }

    func updateGroup(_ group: LampGroup) {
        var updated = collection
        updated.updateGroup(group)
        collection = updated
        persistCollection()
    }

    func removeGroup(id: UUID) {
        var updated = collection
        _ = updated.removeGroup(id: id)
        collection = updated
        persistCollection()
    }

    func setLamps(_ lampIDs: [UUID], inGroup groupID: UUID) {
        var updated = collection
        updated.setLamps(lampIDs, inGroup: groupID)
        collection = updated
        persistCollection()
    }

    func lamps(in group: LampGroup) -> [LightStore] {
        group.lampIDs.compactMap { id in lamps.first(where: { $0.lampID == id }) }
    }

    // MARK: - 分组命令

    /// 向分组内台灯并发下发命令：按各灯能力裁剪，单灯失败不影响其他灯，返回执行汇总。
    @discardableResult
    func applyGroupCommand(_ command: LampGroupCommand, to groupID: UUID) async -> LampGroupExecutionSummary {
        guard let group = collection.groups.first(where: { $0.id == groupID }) else {
            return LampGroupExecutionSummary()
        }
        let stores = lamps(in: group).filter(\.isConfigured)
        let targets = stores.map { store in
            LampGroupTarget(lampID: store.lampID, profile: store.profile, isOn: store.state.isOn)
        }
        let plans = LampGroupCommandPlanner.plan(command: command, targets: targets)
        let skippedIDs = LampGroupCommandPlanner.skippedLampIDs(command: command, targets: targets)
        var summary = LampGroupExecutionSummary()
        for skippedID in skippedIDs {
            summary.recordSkipped(lampID: skippedID)
        }

        let activityID = UUID()
        groupCommandActivity = LampGroupCommandActivity(
            id: activityID,
            groupID: group.id,
            groupName: group.name,
            command: command,
            total: plans.count + skippedIDs.count,
            completed: skippedIDs.count,
            succeeded: 0,
            failed: 0,
            skipped: skippedIDs.count
        )
        defer {
            if groupCommandActivity?.id == activityID {
                groupCommandActivity = nil
            }
        }

        let planByID = Dictionary(uniqueKeysWithValues: plans.map { ($0.lampID, $0.command) })
        await withTaskGroup(of: (UUID, Bool).self) { taskGroup in
            for store in stores {
                guard let planned = planByID[store.lampID] else { continue }
                taskGroup.addTask { @MainActor in
                    let success = await self.executeGroupCommand(planned, on: store)
                    return (store.lampID, success)
                }
            }
            for await (lampID, success) in taskGroup {
                summary.record(lampID: lampID, success: success)
                if var activity = groupCommandActivity, activity.id == activityID {
                    activity.completed += 1
                    if success {
                        activity.succeeded += 1
                    } else {
                        activity.failed += 1
                    }
                    groupCommandActivity = activity
                }
            }
        }
        return summary
    }

    private func executeGroupCommand(_ command: LampGroupCommand, on store: LightStore) async -> Bool {
        switch command {
        case .power(let isOn):
            await store.setPower(isOn)
            return store.state.isOn == isOn
        case .brightness(let value):
            return await store.applyBrightness(value)
        case .colorTemperature(let value):
            return await store.applyColorTemperature(value)
        case .mode(let modeID):
            return await store.applyMode(modeID)
        case .delayOff(let minutes):
            await store.setDelayOff(minutes: minutes)
            return store.state.delayEnabled && store.state.delayMinutes == minutes
        case .cancelDelayOff:
            await store.cancelDelayOff()
            return !store.state.delayEnabled
        }
    }
}
