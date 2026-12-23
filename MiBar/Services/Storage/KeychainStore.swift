import Foundation
import Security
import os.log

/// 本地设备配置与 Token 存储管理：Token 优先保存到 macOS 钥匙串，旧版 UserDefaults 数据自动迁移。
nonisolated enum LocalConfigStore {
    private static let logger = Logger(subsystem: "MiBar", category: "LocalConfigStore")
    private static let tokenService = "com.lujinping.MiBar"
    private static let tokenAccount = "device-token"
    private static let legacyTokenKey = "deviceToken"
    private static let modelKey = "deviceModel"
    private static let storageWarningKey = "pendingStorageWarning"
    static let storageWarningDidChange = Notification.Name("MiBar.StorageWarningDidChange")

    /// 钥匙串迁移或写入失败时展示给用户的提示类型。
    enum StorageWarning: String, Sendable {
        case keychainMigrationFailed
        case keychainSaveFailed

        var message: String {
            switch self {
            case .keychainMigrationFailed:
                return String(localized: "旧版密钥迁移失败，当前会话仍可使用；请检查系统钥匙串后重启应用重试。")
            case .keychainSaveFailed:
                return String(localized: "无法将密钥写入系统钥匙串，重启后需要重新配置；请检查钥匙串权限。")
            }
        }
    }

    private static func reportStorageWarning(_ warning: StorageWarning) {
        UserDefaults.standard.set(warning.rawValue, forKey: storageWarningKey)
        NotificationCenter.default.post(name: storageWarningDidChange, object: warning.rawValue)
    }

    static func currentStorageWarning() -> StorageWarning? {
        guard let raw = UserDefaults.standard.string(forKey: storageWarningKey) else { return nil }
        return StorageWarning(rawValue: raw)
    }

    static func clearStorageWarning() {
        UserDefaults.standard.removeObject(forKey: storageWarningKey)
        NotificationCenter.default.post(name: storageWarningDidChange, object: nil)
    }

    private enum KeychainError: Error {
        case unexpectedStatus(OSStatus)
        case invalidData
    }

    /// 读取保存在本地的设备 token，并自动迁移旧版明文存储。
    static func readToken() -> String? {
        if let legacyToken = UserDefaults.standard.string(forKey: legacyTokenKey),
           !legacyToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if saveKeychainToken(legacyToken) {
                UserDefaults.standard.removeObject(forKey: legacyTokenKey)
                Self.logger.info("🔐 [Storage] 已将旧版 UserDefaults Token 迁移到钥匙串")
            } else {
                // 迁移失败时保留本次会话可用，同时清除旧版明文并提示用户重启后重新配置。
                UserDefaults.standard.removeObject(forKey: legacyTokenKey)
                reportStorageWarning(.keychainMigrationFailed)
                Self.logger.error("❌ [Storage] 钥匙串写入失败，已清除旧版明文 Token；本次会话保留内存值")
            }
            return legacyToken
        }

        do {
            if let token = try readKeychainToken(), !token.isEmpty {
                return token
            }
        } catch {
            Self.logger.warning("⚠️ [Storage] 读取钥匙串 Token 失败: \(String(describing: error), privacy: .public)")
        }
        return nil
    }

    /// 新增或更新钥匙串中的设备 token。钥匙串不可用时返回 false，绝不写入明文 UserDefaults。
    @discardableResult
    static func saveToken(_ token: String) -> Bool {
        let normalized = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else {
            deleteToken()
            return true
        }
        if saveKeychainToken(normalized) {
            UserDefaults.standard.removeObject(forKey: legacyTokenKey)
            return true
        }
        reportStorageWarning(.keychainSaveFailed)
        Self.logger.error("❌ [Storage] 钥匙串写入失败，已拒绝明文回退存储 Token")
        return false
    }

    /// 删除保存在钥匙串及旧版本地偏好中的设备 token。
    static func deleteToken() {
        do {
            try deleteKeychainToken()
        } catch {
            Self.logger.warning("⚠️ [Storage] 删除钥匙串 Token 失败: \(String(describing: error), privacy: .public)")
        }
        UserDefaults.standard.removeObject(forKey: legacyTokenKey)
    }

    /// 读取钥匙串中的设备 token；条目不存在时返回 nil。
    private static func readKeychainToken(account: String = tokenAccount) throws -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: tokenService,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else {
            throw KeychainError.unexpectedStatus(status)
        }
        guard let data = item as? Data,
              let token = String(data: data, encoding: .utf8) else {
            throw KeychainError.invalidData
        }
        return token
    }

    /// 写入或更新钥匙串中的设备 token。
    private static func saveKeychainToken(_ token: String, account: String = tokenAccount) -> Bool {
        let key: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: tokenService,
            kSecAttrAccount as String: account,
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: Data(token.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlocked,
        ]

        let updateStatus = SecItemUpdate(key as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess { return true }
        guard updateStatus == errSecItemNotFound else {
            Self.logger.error("❌ [Storage] 更新钥匙串 Token 失败: OSStatus=\(updateStatus)")
            return false
        }

        var newItem = key
        newItem[kSecValueData as String] = Data(token.utf8)
        newItem[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlocked
        let addStatus = SecItemAdd(newItem as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            Self.logger.error("❌ [Storage] 写入钥匙串 Token 失败: OSStatus=\(addStatus)")
            return false
        }
        return true
    }

    /// 删除钥匙串中的设备 token，条目不存在时视为成功。
    private static func deleteKeychainToken(account: String = tokenAccount) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: tokenService,
            kSecAttrAccount as String: account,
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError.unexpectedStatus(status)
        }
    }

    // MARK: - 多台灯存储

    private static let lampCollectionKey = "lampCollection.v1"
    private static let lampTokenAccountPrefix = "device-token."
    private static let lampFallbackTokenPrefix = "deviceToken."

    /// 读取指定台灯独立保存的 Token（优先钥匙串，兼容一次性读取旧版明文遗留）。
    static func readToken(for lampID: UUID) -> String? {
        let account = lampTokenAccountPrefix + lampID.uuidString
        let fallbackKey = lampFallbackTokenPrefix + lampID.uuidString
        if let token = try? readKeychainToken(account: account), !token.isEmpty {
            return token
        }
        if let fallback = UserDefaults.standard.string(forKey: fallbackKey),
           !fallback.isEmpty {
            if saveKeychainToken(fallback, account: account) {
                UserDefaults.standard.removeObject(forKey: fallbackKey)
                Self.logger.info("🔐 [Storage] 已将台灯旧版明文 Token 迁移到钥匙串")
            } else {
                UserDefaults.standard.removeObject(forKey: fallbackKey)
                reportStorageWarning(.keychainMigrationFailed)
                Self.logger.error("❌ [Storage] 台灯旧版明文 Token 迁移钥匙串失败，已清除旧版明文；本次会话保留内存值")
            }
            return fallback
        }
        return nil
    }

    /// 保存指定台灯的 Token。钥匙串不可用时返回 false，绝不写入明文 UserDefaults。
    @discardableResult
    static func saveToken(_ token: String, for lampID: UUID) -> Bool {
        let normalized = token.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let account = lampTokenAccountPrefix + lampID.uuidString
        let fallbackKey = lampFallbackTokenPrefix + lampID.uuidString
        guard !normalized.isEmpty else {
            deleteToken(for: lampID)
            return true
        }
        if saveKeychainToken(normalized, account: account) {
            UserDefaults.standard.removeObject(forKey: fallbackKey)
            return true
        }
        reportStorageWarning(.keychainSaveFailed)
        Self.logger.error("❌ [Storage] 台灯 Token 钥匙串写入失败，已拒绝明文回退存储")
        return false
    }

    /// 删除指定台灯独立保存的 Token。
    static func deleteToken(for lampID: UUID) {
        let account = lampTokenAccountPrefix + lampID.uuidString
        do {
            try deleteKeychainToken(account: account)
        } catch {
            Self.logger.warning("⚠️ [Storage] 删除台灯钥匙串 Token 失败: \(String(describing: error), privacy: .public)")
        }
        UserDefaults.standard.removeObject(forKey: lampFallbackTokenPrefix + lampID.uuidString)
    }

    /// 读取多台灯集合配置（非敏感字段）。
    static func readLampCollection() -> LampCollection? {
        guard let data = UserDefaults.standard.data(forKey: lampCollectionKey) else { return nil }
        return try? JSONDecoder().decode(LampCollection.self, from: data)
    }

    /// 保存多台灯集合配置。
    static func saveLampCollection(_ collection: LampCollection) {
        if let data = try? JSONEncoder().encode(collection) {
            UserDefaults.standard.set(data, forKey: lampCollectionKey)
        }
    }

    /// 清理旧版单台灯遗留的本地配置与 Token（完成迁移后调用）。
    static func deleteLegacyDeviceConfig() {
        UserDefaults.standard.removeObject(forKey: "deviceHost")
        UserDefaults.standard.removeObject(forKey: modelKey)
        UserDefaults.standard.removeObject(forKey: legacyTokenKey)
        do {
            try deleteKeychainToken()
        } catch {
            Self.logger.warning("⚠️ [Storage] 删除旧版钥匙串 Token 失败: \(String(describing: error), privacy: .public)")
        }
    }

    /// 读取已识别台灯型号标识。
    static func readDeviceModel() -> String {
        UserDefaults.standard.string(forKey: modelKey) ?? ""
    }

    /// 保存已识别台灯型号标识。
    static func saveDeviceModel(_ model: String) {
        let normalized = model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if normalized.isEmpty {
            UserDefaults.standard.removeObject(forKey: modelKey)
        } else {
            UserDefaults.standard.set(normalized, forKey: modelKey)
        }
    }

    /// 删除已保存的台灯型号标识。
    static func deleteDeviceModel() {
        UserDefaults.standard.removeObject(forKey: modelKey)
    }

    // MARK: - 温湿度计 BindKey（钥匙串）

    private static let thermometerConfigKey = "thermometerConfig"
    private static let thermometerBindKeyAccountPrefix = "thermometer-bindkey."
    private static let legacyThermometerBindKeyFallbackPrefix = "thermometerBindKey."

    /// 规范化用于钥匙串 account 的 MAC（12 位大写）；无效时返回空字符串。
    private static func thermometerBindKeyAccount(mac: String) -> String {
        let normalized = mac.normalizedMACAddress
        guard normalized.count == 12 else { return "" }
        return thermometerBindKeyAccountPrefix + normalized
    }

    /// 读取指定温湿度计 BindKey（钥匙串优先，兼容一次性读取旧版明文遗留）。
    static func readThermometerBindKey(for mac: String) -> String {
        let normalizedMAC = mac.normalizedMACAddress
        guard normalizedMAC.count == 12 else { return "" }
        let account = thermometerBindKeyAccountPrefix + normalizedMAC
        let legacyFallbackKey = legacyThermometerBindKeyFallbackPrefix + normalizedMAC
        if let value = try? readKeychainToken(account: account), !value.isEmpty {
            return value
        }
        if let fallback = UserDefaults.standard.string(forKey: legacyFallbackKey),
           !fallback.isEmpty {
            if saveKeychainToken(fallback, account: account) {
                UserDefaults.standard.removeObject(forKey: legacyFallbackKey)
                Self.logger.info("🔐 [Storage] 已将温湿度计旧版明文 BindKey 迁移到钥匙串 [MAC: \(normalizedMAC, privacy: .public)]")
            } else {
                UserDefaults.standard.removeObject(forKey: legacyFallbackKey)
                reportStorageWarning(.keychainMigrationFailed)
                Self.logger.error("❌ [Storage] 温湿度计旧版明文 BindKey 迁移钥匙串失败，已清除旧版明文；本次会话保留内存值 [MAC: \(normalizedMAC, privacy: .public)]")
            }
            return fallback
        }
        return ""
    }

    /// 保存指定温湿度计 BindKey。钥匙串不可用时返回 false，绝不写入明文 UserDefaults。
    @discardableResult
    static func saveThermometerBindKey(_ bindKey: String, for mac: String) -> Bool {
        let normalizedMAC = mac.normalizedMACAddress
        guard normalizedMAC.count == 12 else { return false }
        let normalized = bindKey.normalizedHexKey
        let account = thermometerBindKeyAccountPrefix + normalizedMAC
        let legacyFallbackKey = legacyThermometerBindKeyFallbackPrefix + normalizedMAC
        guard !normalized.isEmpty else {
            deleteThermometerBindKey(for: normalizedMAC)
            return true
        }
        if saveKeychainToken(normalized, account: account) {
            UserDefaults.standard.removeObject(forKey: legacyFallbackKey)
            return true
        }
        reportStorageWarning(.keychainSaveFailed)
        Self.logger.error("❌ [Storage] 温湿度计 BindKey 钥匙串写入失败，已拒绝明文回退存储 [MAC: \(normalizedMAC, privacy: .public)]")
        return false
    }

    /// 删除指定温湿度计 BindKey。
    static func deleteThermometerBindKey(for mac: String) {
        let normalizedMAC = mac.normalizedMACAddress
        guard normalizedMAC.count == 12 else { return }
        let account = thermometerBindKeyAccountPrefix + normalizedMAC
        do {
            try deleteKeychainToken(account: account)
        } catch {
            Self.logger.warning("⚠️ [Storage] 删除温湿度计 BindKey 失败 [MAC: \(normalizedMAC, privacy: .public)]: \(String(describing: error), privacy: .public)")
        }
        UserDefaults.standard.removeObject(forKey: legacyThermometerBindKeyFallbackPrefix + normalizedMAC)
    }

    /// 将配置中的 BindKey 落盘到钥匙串（仅钥匙串，不写明文）。返回是否全部成功。
    @discardableResult
    private static func persistThermometerBindKeys(from config: ThermometerConfiguration) -> Bool {
        var allSucceeded = true
        for device in config.devices {
            let mac = device.normalizedMAC
            let key = device.normalizedBindKey
            guard mac.count == 12, !key.isEmpty else { continue }
            if !saveThermometerBindKey(key, for: mac) {
                allSucceeded = false
            }
        }
        return allSucceeded
    }

    /// 从钥匙串为配置补全 BindKey（内存态）。
    private static func hydrateThermometerBindKeys(_ config: ThermometerConfiguration) -> ThermometerConfiguration {
        var hydrated = config
        for index in hydrated.devices.indices {
            let mac = hydrated.devices[index].normalizedMAC
            guard mac.count == 12 else { continue }
            let stored = readThermometerBindKey(for: mac)
            if !stored.isEmpty {
                hydrated.devices[index].bindKey = stored
            }
        }
        return hydrated
    }

    /// 仅用于从旧版（含明文 bindKey）JSON 迁移的解码模型。
    private struct LegacyThermometerDeviceRecord: Decodable {
        var name: String?
        var mac: String?
        var bindKey: String?
        var modelType: ThermometerModelType?
        var isPrimary: Bool?
    }

    private struct LegacyThermometerConfigurationRecord: Decodable {
        var devices: [LegacyThermometerDeviceRecord]?
        var showInMenuBar: Bool?
        var cycleInMenuBar: Bool?
        // 兼容更老的单设备扁平结构
        var mac: String?
        var bindKey: String?
        var name: String?
    }

    private static func legacyThermometerDevices(from legacy: LegacyThermometerConfigurationRecord) -> [ThermometerDevice] {
        if let legacyDevices = legacy.devices, !legacyDevices.isEmpty {
            return legacyDevices.map { item in
                ThermometerDevice(
                    name: item.name ?? String(localized: "米家温湿度计"),
                    mac: item.mac ?? "",
                    bindKey: item.bindKey ?? "",
                    modelType: item.modelType ?? .v3Mini,
                    isPrimary: item.isPrimary ?? false
                )
            }
        }
        if let mac = legacy.mac, !mac.isEmpty {
            let type = ThermometerModelType.from(modelString: legacy.name ?? "")
            return [
                ThermometerDevice(
                    name: legacy.name ?? String(localized: "米家智能温湿度计"),
                    mac: mac,
                    bindKey: legacy.bindKey ?? "",
                    modelType: type,
                    isPrimary: true
                )
            ]
        }
        return []
    }

    /// 读取保存在本地的温湿度计配置（含旧版明文 BindKey 自动迁移到钥匙串）。
    static func readThermometerConfig() -> ThermometerConfiguration {
        guard let data = UserDefaults.standard.data(forKey: thermometerConfigKey) else {
            return ThermometerConfiguration()
        }

        // 1) 优先按当前（不含 bindKey 的）格式解码。注意：旧版 plist 也可能因未知键被忽略而解码成功，
        //    因此还需额外探测 legacy 明文字段并做一次性迁移。
        if let config = try? JSONDecoder().decode(ThermometerConfiguration.self, from: data) {
            var hydrated = hydrateThermometerBindKeys(config)

            if let legacy = try? JSONDecoder().decode(LegacyThermometerConfigurationRecord.self, from: data) {
                let legacyDevices = legacyThermometerDevices(from: legacy)
                let legacyPairs: [(mac: String, key: String)] = legacyDevices.compactMap { dev in
                    let mac = dev.normalizedMAC
                    let key = dev.normalizedBindKey
                    guard mac.count == 12, !key.isEmpty else { return nil }
                    return (mac, key)
                }
                if !legacyPairs.isEmpty {
                    var allPersisted = true
                    for pair in legacyPairs {
                        if !saveThermometerBindKey(pair.key, for: pair.mac) {
                            allPersisted = false
                        }
                    }
                    // 将旧明文值合并进内存（供本次会话使用）；钥匙串已有值仍以钥匙串为准。
                    for pair in legacyPairs {
                        if let idx = hydrated.devices.firstIndex(where: { $0.normalizedMAC == pair.mac }),
                           hydrated.devices[idx].bindKey.isEmpty {
                            hydrated.devices[idx].bindKey = pair.key
                        }
                    }
                    hydrated = hydrateThermometerBindKeys(hydrated)
                    if allPersisted {
                        // 仅在钥匙串写入全部成功后重写为无密钥 plist，清除旧明文。
                        saveThermometerConfig(hydrated)
                        Self.logger.info("🔐 [Storage] 已将旧版温湿度计 BindKey 迁移到钥匙串并清除明文")
                    } else {
                        // 钥匙串写入失败：保留内存值供本次会话使用，但绝不重写旧 plist（避免再次写入/破坏明文）。
                        reportStorageWarning(.keychainMigrationFailed)
                        Self.logger.error("❌ [Storage] 部分温湿度计 BindKey 迁移到钥匙串失败；本次会话保留内存值，旧版明文文件暂不改写以便下次重试")
                    }
                    return hydrated
                }
            }

            // 无旧版明文需要迁移；正常从钥匙串补全后返回（plist 已是无密钥格式）。
            return hydrated
        }

        // 2) 兼容旧版含明文 bindKey 的格式（当前格式解码失败时）。
        if let legacy = try? JSONDecoder().decode(LegacyThermometerConfigurationRecord.self, from: data) {
            let devices = legacyThermometerDevices(from: legacy)
            let migrated = ThermometerConfiguration(
                devices: devices,
                showInMenuBar: legacy.showInMenuBar ?? false,
                cycleInMenuBar: legacy.cycleInMenuBar ?? false
            )
            let bindKeyPersisted = persistThermometerBindKeys(from: migrated)
            if bindKeyPersisted {
                saveThermometerConfig(migrated)
                Self.logger.info("🔐 [Storage] 已将旧版温湿度计 BindKey 迁移到钥匙串并清除明文")
            } else {
                // 钥匙串写入失败：保留内存中的 bindKey 供本次会话使用。
                // 不重写旧版 plist（避免任何明文再次写入的风险），下次启动可重试迁移。
                reportStorageWarning(.keychainMigrationFailed)
                Self.logger.error("❌ [Storage] 部分温湿度计 BindKey 迁移到钥匙串失败；本次会话保留内存值，旧版明文文件暂不改写以便下次重试")
                return migrated
            }
            return hydrateThermometerBindKeys(migrated)
        }

        return ThermometerConfiguration()
    }

    /// 保存温湿度计配置（BindKey 仅写入钥匙串，plist 不含 bindKey）。返回 BindKey 是否全部落盘成功。
    @discardableResult
    static func saveThermometerConfig(_ config: ThermometerConfiguration) -> Bool {
        // 先把 bindKey 落钥匙串；失败时仍保存无密钥配置骨架，避免明文落盘。
        let bindKeyPersisted = persistThermometerBindKeys(from: config)
        if !bindKeyPersisted {
            reportStorageWarning(.keychainSaveFailed)
            Self.logger.error("❌ [Storage] 保存温湿度计配置时部分 BindKey 未能写入钥匙串；配置骨架将以无明文形式保存")
        }
        guard let data = try? JSONEncoder().encode(config) else {
            reportStorageWarning(.keychainSaveFailed)
            return false
        }
        UserDefaults.standard.set(data, forKey: thermometerConfigKey)
        return bindKeyPersisted
    }

    /// 删除温湿度计配置及其对应的钥匙串 BindKey。
    static func deleteThermometerConfig() {
        // 先读出现有配置以枚举需要删除的钥匙串条目。
        if let data = UserDefaults.standard.data(forKey: thermometerConfigKey) {
            if let config = try? JSONDecoder().decode(ThermometerConfiguration.self, from: data) {
                for device in config.devices {
                    deleteThermometerBindKey(for: device.normalizedMAC)
                }
            } else if let legacy = try? JSONDecoder().decode(LegacyThermometerConfigurationRecord.self, from: data) {
                let legacyDevices = legacy.devices ?? []
                for item in legacyDevices {
                    if let mac = item.mac { deleteThermometerBindKey(for: mac) }
                }
                if let mac = legacy.mac { deleteThermometerBindKey(for: mac) }
            }
        }
        UserDefaults.standard.removeObject(forKey: thermometerConfigKey)
    }

    private static let hotKeyShortcutKey = "globalHotKeyShortcut"

    /// 读取用户自定义的全局快捷键，未配置时返回默认值 ⌥⌘L。
    static func readHotKeyShortcut() -> HotKeyShortcut {
        guard let data = UserDefaults.standard.data(forKey: hotKeyShortcutKey),
              let shortcut = try? JSONDecoder().decode(HotKeyShortcut.self, from: data) else {
            return .default
        }
        return shortcut
    }

    /// 保存用户自定义的全局快捷键。
    static func saveHotKeyShortcut(_ shortcut: HotKeyShortcut) {
        if let data = try? JSONEncoder().encode(shortcut) {
            UserDefaults.standard.set(data, forKey: hotKeyShortcutKey)
        }
    }

    private static let menuBarPreferencesKey = "menuBarPreferences"

    /// 读取菜单栏显示偏好（图标样式、配色、摘要格式、延时倒计时），缺失字段使用默认值。
    static func readMenuBarPreferences() -> MenuBarPreferences {
        guard let data = UserDefaults.standard.data(forKey: menuBarPreferencesKey),
              let preferences = try? JSONDecoder().decode(MenuBarPreferences.self, from: data) else {
            return MenuBarPreferences()
        }
        return preferences
    }

    /// 保存菜单栏显示偏好。
    static func saveMenuBarPreferences(_ preferences: MenuBarPreferences) {
        if let data = try? JSONEncoder().encode(preferences) {
            UserDefaults.standard.set(data, forKey: menuBarPreferencesKey)
        }
    }

    private static let cloudThermometersKey = "cloudThermometerRecords"

    /// 仅用于从旧版（含明文 bindKey）云端缓存迁移的解码模型。
    private struct LegacyCloudThermometerRecord: Decodable {
        var did: String?
        var name: String?
        var model: String?
        var mac: String?
        var bindKey: String?
    }

    /// 读取已缓存的米家账号温湿度计凭据列表（BindKey 从钥匙串补全，兼容旧版明文迁移）。
    static func readCachedCloudThermometers() -> [CloudThermometerRecord] {
        guard let data = UserDefaults.standard.data(forKey: cloudThermometersKey) else {
            return []
        }

        // 注意：旧版 plist 含明文 bindKey，但新 CodingKeys 会忽略未知键，JSONDecoder 仍会解码成功，
        // 因此必须先探测旧版明文字段并迁移；否则直接重写无密钥缓存会把旧 BindKey 永久抹掉。
        let legacy = try? JSONDecoder().decode([LegacyCloudThermometerRecord].self, from: data)
        let legacyPairs: [(mac: String, key: String)] = (legacy ?? []).compactMap { item in
            let mac = (item.mac ?? "").normalizedMACAddress
            let key = (item.bindKey ?? "").normalizedHexKey
            guard mac.count == 12, !key.isEmpty else { return nil }
            return (mac, key)
        }

        if let list = try? JSONDecoder().decode([CloudThermometerRecord].self, from: data) {
            var hydrated = hydrateCloudThermometerBindKeys(list)
            if !legacyPairs.isEmpty {
                var allPersisted = true
                for pair in legacyPairs {
                    if !saveThermometerBindKey(pair.key, for: pair.mac) {
                        allPersisted = false
                    }
                }
                // 将旧明文值合并进内存（供本次会话使用）；钥匙串已有值仍以钥匙串为准。
                for pair in legacyPairs {
                    if let idx = hydrated.firstIndex(where: { $0.normalizedMAC == pair.mac }),
                       hydrated[idx].bindKey.isEmpty {
                        hydrated[idx].bindKey = pair.key
                    }
                }
                hydrated = hydrateCloudThermometerBindKeys(hydrated)
                if allPersisted {
                    // 仅在钥匙串写入全部成功后重写为无密钥 plist，清除旧明文。
                    saveCachedCloudThermometers(hydrated)
                    Self.logger.info("🔐 [Storage] 已将旧版云端温湿度计 BindKey 缓存迁移到钥匙串并清除明文")
                } else {
                    // 钥匙串写入失败：保留内存值供本次会话使用，不重写旧 plist 以便下次重试。
                    Self.logger.error("❌ [Storage] 部分云端温湿度计 BindKey 迁移到钥匙串失败；本次会话保留内存值，旧版明文文件暂不改写以便下次重试")
                }
                return hydrated
            }
            // 无旧版明文需要迁移：plist 已是无密钥格式，仅从钥匙串补全内存值。
            return hydrated
        }

        // 当前格式解码失败时，尝试旧版明文 bindKey 迁移。
        guard let legacy else {
            return []
        }
        let migrated = legacy.map { item in
            CloudThermometerRecord(
                did: item.did ?? "",
                name: item.name ?? "",
                model: item.model ?? "",
                mac: item.mac,
                bindKey: item.bindKey ?? ""
            )
        }
        let persisted = persistCloudThermometerBindKeys(from: migrated)
        if persisted {
            saveCachedCloudThermometers(migrated)
            Self.logger.info("🔐 [Storage] 已将旧版云端温湿度计 BindKey 缓存迁移到钥匙串并清除明文")
        } else {
            Self.logger.error("❌ [Storage] 部分云端温湿度计 BindKey 迁移到钥匙串失败；本次会话保留内存值，旧版明文文件暂不改写以便下次重试")
        }
        return hydrateCloudThermometerBindKeys(migrated)
    }

    /// 保存米家账号温湿度计凭据缓存（BindKey 仅写入钥匙串，plist 不含 bindKey）。
    static func saveCachedCloudThermometers(_ records: [CloudThermometerRecord]) {
        let persisted = persistCloudThermometerBindKeys(from: records)
        if !persisted {
            Self.logger.error("❌ [Storage] 保存云端温湿度计缓存时部分 BindKey 未能写入钥匙串；缓存将以无明文形式保存")
        }
        if let data = try? JSONEncoder().encode(records) {
            UserDefaults.standard.set(data, forKey: cloudThermometersKey)
        }
    }

    @discardableResult
    private static func persistCloudThermometerBindKeys(from records: [CloudThermometerRecord]) -> Bool {
        var allSucceeded = true
        for record in records {
            let mac = record.normalizedMAC
            let key = record.bindKey.normalizedHexKey
            guard mac.count == 12, !key.isEmpty else { continue }
            if !saveThermometerBindKey(key, for: mac) {
                allSucceeded = false
            }
        }
        return allSucceeded
    }

    private static func hydrateCloudThermometerBindKeys(_ records: [CloudThermometerRecord]) -> [CloudThermometerRecord] {
        records.map { record in
            let mac = record.normalizedMAC
            guard mac.count == 12 else { return record }
            let stored = readThermometerBindKey(for: mac)
            guard !stored.isEmpty else { return record }
            var hydrated = record
            hydrated.bindKey = stored
            return hydrated
        }
    }
}

/// 兼容别名
typealias KeychainStore = LocalConfigStore
