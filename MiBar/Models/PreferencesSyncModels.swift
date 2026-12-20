import Foundation

/// 跨设备同步白名单键：仅同步界面偏好与全局快捷键，
/// 绝不包含台灯 Token、设备 IP、温湿度计 BindKey、历史数据或用量统计。
nonisolated enum PreferencesSyncKey: String, CaseIterable, Codable, Sendable {
    case menuBarPreferences = "sync.menuBarPreferences.v1"
    case hotKeyShortcut = "sync.hotKeyShortcut.v1"
}

/// 带最后修改时间的同步记录，用于 last-writer-wins 合并。
nonisolated struct PreferencesSyncRecord<Value: Codable & Equatable & Sendable>: Codable, Equatable, Sendable {
    var value: Value
    var modifiedAt: Date
    var schemaVersion: Int

    init(value: Value, modifiedAt: Date = Date(), schemaVersion: Int = 1) {
        self.value = value
        self.modifiedAt = modifiedAt
        self.schemaVersion = schemaVersion
    }
}

/// 合并结果来源。
nonisolated enum PreferencesSyncSource: Equatable, Sendable {
    case none
    case local
    case remote
}

/// 偏好同步纯逻辑策略：白名单与时间戳合并规则。
nonisolated enum PreferencesSyncPolicy {
    /// 允许写入云端键值存储的全部键（白名单），用于约束同步范围。
    static let allowedCloudKeys: Set<String> = Set(PreferencesSyncKey.allCases.map(\.rawValue))

    /// 比较本地与远端记录，按最后修改时间取较新者；时间相同保留本地；均缺失返回 `.none`。
    static func resolve<Value>(
        local: PreferencesSyncRecord<Value>?,
        remote: PreferencesSyncRecord<Value>?
    ) -> (record: PreferencesSyncRecord<Value>?, source: PreferencesSyncSource) {
        switch (local, remote) {
        case (nil, nil):
            return (nil, .none)
        case (let local?, nil):
            return (local, .local)
        case (nil, let remote?):
            return (remote, .remote)
        case (let local?, let remote?):
            if remote.modifiedAt > local.modifiedAt {
                return (remote, .remote)
            }
            return (local, .local)
        }
    }
}
