import Foundation

/// 台灯连接参数校验（纯逻辑，供存储、迁移与界面复用）。
nonisolated enum LampValidation {
    static func isValidToken(_ rawToken: String) -> Bool {
        let normalized = rawToken.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return normalized.count == 32 && Data(hexString: normalized)?.count == 16
    }

    static func isValidHost(_ rawHost: String) -> Bool {
        rawHost.trimmingCharacters(in: .whitespacesAndNewlines).isValidIPv4Address
    }
}

/// 单台台灯的持久化配置（不包含 Token；Token 按灯独立保存在钥匙串）。
nonisolated struct LampConfiguration: Codable, Identifiable, Equatable, Sendable {
    var id: UUID
    var name: String
    var host: String
    var model: String
    var did: String?
    var createdAt: Date

    init(
        id: UUID = UUID(),
        name: String = "",
        host: String,
        model: String = "",
        did: String? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.host = host
        self.model = model
        self.did = did
        self.createdAt = createdAt
    }

    var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// 台灯分组：仅保存成员台灯 ID，不包含任何密钥或网络信息。
nonisolated struct LampGroup: Codable, Identifiable, Equatable, Sendable {
    var id: UUID
    var name: String
    var lampIDs: [UUID]

    init(id: UUID = UUID(), name: String, lampIDs: [UUID] = []) {
        self.id = id
        self.name = name
        self.lampIDs = lampIDs
    }

    var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// 多台灯集合：当前选中台灯、全部台灯配置与分组。
nonisolated struct LampCollection: Codable, Equatable, Sendable {
    var selectedLampID: UUID?
    var lamps: [LampConfiguration]
    var groups: [LampGroup]

    init(
        selectedLampID: UUID? = nil,
        lamps: [LampConfiguration] = [],
        groups: [LampGroup] = []
    ) {
        self.selectedLampID = selectedLampID
        self.lamps = lamps
        self.groups = groups
    }

    /// 旧版单台灯配置迁移：host 与 token 均有效时生成默认台灯与「全部台灯」分组。
    static func migratingLegacy(
        host rawHost: String,
        token rawToken: String,
        model rawModel: String,
        name: String = "",
        defaultGroupName: String
    ) -> LampCollection? {
        let host = rawHost.trimmingCharacters(in: .whitespacesAndNewlines)
        let token = rawToken.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard LampValidation.isValidHost(host), LampValidation.isValidToken(token) else { return nil }
        let lamp = LampConfiguration(
            name: name,
            host: host,
            model: rawModel.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        )
        let group = LampGroup(name: defaultGroupName, lampIDs: [lamp.id])
        return LampCollection(selectedLampID: lamp.id, lamps: [lamp], groups: [group])
    }

    var selectedLamp: LampConfiguration? {
        guard let selectedLampID else { return lamps.first }
        return lamps.first(where: { $0.id == selectedLampID }) ?? lamps.first
    }

    func lamp(id: UUID) -> LampConfiguration? {
        lamps.first(where: { $0.id == id })
    }

    func group(id: UUID) -> LampGroup? {
        groups.first(where: { $0.id == id })
    }

    /// 新增台灯并加入默认分组（无分组时自动创建）；返回新配置。
    @discardableResult
    mutating func addLamp(_ lamp: LampConfiguration, defaultGroupName: String) -> LampConfiguration {
        lamps.append(lamp)
        if let index = groups.firstIndex(where: { $0.name == defaultGroupName }) {
            if !groups[index].lampIDs.contains(lamp.id) {
                groups[index].lampIDs.append(lamp.id)
            }
        } else {
            groups.append(LampGroup(name: defaultGroupName, lampIDs: [lamp.id]))
        }
        if selectedLampID == nil {
            selectedLampID = lamp.id
        }
        return lamp
    }

    @discardableResult
    mutating func removeLamp(id: UUID) -> LampConfiguration? {
        guard let index = lamps.firstIndex(where: { $0.id == id }) else { return nil }
        let removed = lamps.remove(at: index)
        for groupIndex in groups.indices {
            groups[groupIndex].lampIDs.removeAll(where: { $0 == id })
        }
        if selectedLampID == id {
            selectedLampID = lamps.first?.id
        }
        return removed
    }

    mutating func updateLamp(_ lamp: LampConfiguration) {
        guard let index = lamps.firstIndex(where: { $0.id == lamp.id }) else { return }
        lamps[index] = lamp
    }

    @discardableResult
    mutating func addGroup(name: String, lampIDs: [UUID] = []) -> LampGroup? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let validIDs = lampIDs.filter { id in lamps.contains(where: { $0.id == id }) }
        var seen = Set<UUID>()
        let uniqueIDs = validIDs.filter { seen.insert($0).inserted }
        let group = LampGroup(name: trimmed, lampIDs: uniqueIDs)
        groups.append(group)
        return group
    }

    mutating func updateGroup(_ group: LampGroup) {
        guard let index = groups.firstIndex(where: { $0.id == group.id }) else { return }
        var sanitized = group
        sanitized.lampIDs = group.lampIDs.filter { id in lamps.contains(where: { $0.id == id }) }
        groups[index] = sanitized
    }

    @discardableResult
    mutating func removeGroup(id: UUID) -> LampGroup? {
        guard let index = groups.firstIndex(where: { $0.id == id }) else { return nil }
        return groups.remove(at: index)
    }

    mutating func setLamps(_ lampIDs: [UUID], inGroup groupID: UUID) {
        guard let index = groups.firstIndex(where: { $0.id == groupID }) else { return }
        groups[index].lampIDs = lampIDs.filter { id in lamps.contains(where: { $0.id == id }) }
    }

    /// 规范化分组：清理失效成员、合并同名分组，并合并历史遗留的重复「全部台灯」默认分组。
    /// 返回是否发生变更。
    @discardableResult
    mutating func normalizeGroups(defaultGroupName: String) -> Bool {
        var changed = false
        let validIDs = Set(lamps.map(\.id))

        for index in groups.indices {
            var seen = Set<UUID>()
            let filtered = groups[index].lampIDs.filter { validIDs.contains($0) && seen.insert($0).inserted }
            if filtered != groups[index].lampIDs {
                groups[index].lampIDs = filtered
                changed = true
            }
        }

        let legacyDefaultNames: Set<String> = ["全部台灯", "All Lamps"]
        let defaultNames = legacyDefaultNames.union([defaultGroupName])
        if !validIDs.isEmpty {
            let defaultIndices = groups.indices.filter { index in
                defaultNames.contains(groups[index].name) && Set(groups[index].lampIDs) == validIDs
            }
            if defaultIndices.count > 1 {
                let keeperIndex = defaultIndices.first(where: { groups[$0].name == defaultGroupName }) ?? defaultIndices[0]
                let keeperID = groups[keeperIndex].id
                for index in defaultIndices.reversed() where groups[index].id != keeperID {
                    groups.remove(at: index)
                    changed = true
                }
                if let index = groups.firstIndex(where: { $0.id == keeperID }), groups[index].name != defaultGroupName {
                    groups[index].name = defaultGroupName
                    changed = true
                }
            } else if defaultIndices.count == 1 {
                let index = defaultIndices[0]
                if groups[index].name != defaultGroupName {
                    groups[index].name = defaultGroupName
                    changed = true
                }
            }
        }

        var seenNames: [String: Int] = [:]
        var merged: [LampGroup] = []
        for group in groups {
            let key = group.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if let existing = seenNames[key] {
                for id in group.lampIDs where !merged[existing].lampIDs.contains(id) {
                    merged[existing].lampIDs.append(id)
                }
                changed = true
            } else {
                seenNames[key] = merged.count
                merged.append(group)
            }
        }
        groups = merged
        return changed
    }

    mutating func ensureValidSelection() {
        if let selectedLampID, lamps.contains(where: { $0.id == selectedLampID }) { return }
        selectedLampID = lamps.first?.id
    }
}
