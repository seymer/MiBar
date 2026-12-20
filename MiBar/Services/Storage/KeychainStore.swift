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
                Self.logger.warning("⚠️ [Storage] 钥匙串写入失败，暂保留旧版本地 Token")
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

    /// 新增或更新钥匙串中的设备 token；钥匙串不可用时保留本地回退存储。
    static func saveToken(_ token: String) {
        let normalized = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else {
            deleteToken()
            return
        }
        if saveKeychainToken(normalized) {
            UserDefaults.standard.removeObject(forKey: legacyTokenKey)
        } else {
            Self.logger.warning("⚠️ [Storage] 钥匙串写入失败，回退到本地偏好存储")
            UserDefaults.standard.set(normalized, forKey: legacyTokenKey)
        }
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
        ]

        let updateStatus = SecItemUpdate(key as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess { return true }
        guard updateStatus == errSecItemNotFound else {
            Self.logger.error("❌ [Storage] 更新钥匙串 Token 失败: OSStatus=\(updateStatus)")
            return false
        }

        var newItem = key
        newItem[kSecValueData as String] = Data(token.utf8)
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

    /// 读取指定台灯独立保存的 Token（优先钥匙串，失败时回退本地偏好）。
    static func readToken(for lampID: UUID) -> String? {
        let account = lampTokenAccountPrefix + lampID.uuidString
        if let token = try? readKeychainToken(account: account), !token.isEmpty {
            return token
        }
        if let fallback = UserDefaults.standard.string(forKey: lampFallbackTokenPrefix + lampID.uuidString),
           !fallback.isEmpty {
            return fallback
        }
        return nil
    }

    /// 保存指定台灯的 Token；钥匙串不可用时回退到本地偏好。
    static func saveToken(_ token: String, for lampID: UUID) {
        let normalized = token.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let account = lampTokenAccountPrefix + lampID.uuidString
        let fallbackKey = lampFallbackTokenPrefix + lampID.uuidString
        guard !normalized.isEmpty else {
            deleteToken(for: lampID)
            return
        }
        if saveKeychainToken(normalized, account: account) {
            UserDefaults.standard.removeObject(forKey: fallbackKey)
        } else {
            Self.logger.warning("⚠️ [Storage] 台灯 Token 钥匙串写入失败，回退到本地偏好存储")
            UserDefaults.standard.set(normalized, forKey: fallbackKey)
        }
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

    private static let thermometerConfigKey = "thermometerConfig"

    /// 读取保存在本地的温湿度计配置（含旧版单设备自动迁移）。
    static func readThermometerConfig() -> ThermometerConfiguration {
        guard let data = UserDefaults.standard.data(forKey: thermometerConfigKey) else {
            return ThermometerConfiguration()
        }
        if let config = try? JSONDecoder().decode(ThermometerConfiguration.self, from: data) {
            return config
        }
        // 兼容迁移旧版单配置
        struct OldThermometerConfig: Decodable {
            var mac: String?
            var bindKey: String?
            var name: String?
            var showInMenuBar: Bool?
        }
        if let oldConfig = try? JSONDecoder().decode(OldThermometerConfig.self, from: data),
           let mac = oldConfig.mac, !mac.isEmpty {
            let migrated = ThermometerConfiguration(
                mac: mac,
                bindKey: oldConfig.bindKey ?? "",
                name: oldConfig.name ?? "米家智能温湿度计",
                showInMenuBar: oldConfig.showInMenuBar ?? true
            )
            saveThermometerConfig(migrated)
            return migrated
        }
        return ThermometerConfiguration()
    }

    /// 保存温湿度计配置。
    static func saveThermometerConfig(_ config: ThermometerConfiguration) {
        if let data = try? JSONEncoder().encode(config) {
            UserDefaults.standard.set(data, forKey: thermometerConfigKey)
        }
    }

    /// 删除温湿度计配置。
    static func deleteThermometerConfig() {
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

    /// 读取已缓存的米家账号温湿度计凭据列表。
    static func readCachedCloudThermometers() -> [CloudThermometerRecord] {
        guard let data = UserDefaults.standard.data(forKey: cloudThermometersKey),
              let list = try? JSONDecoder().decode([CloudThermometerRecord].self, from: data) else {
            return []
        }
        return list
    }

    /// 保存米家账号温湿度计凭据缓存。
    static func saveCachedCloudThermometers(_ records: [CloudThermometerRecord]) {
        if let data = try? JSONEncoder().encode(records) {
            UserDefaults.standard.set(data, forKey: cloudThermometersKey)
        }
    }
}

/// 兼容别名
typealias KeychainStore = LocalConfigStore
