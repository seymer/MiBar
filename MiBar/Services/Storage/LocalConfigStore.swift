import Foundation
import Security
import os.log

/// 本地设备配置与密钥存储管理：密钥保存在应用沙盒的 UserDefaults 中（不再访问 macOS 钥匙串），
/// 避免无公证 ad-hoc 签名每次安装/重启反复弹出钥匙串密码授权。
nonisolated enum LocalConfigStore {
    private static let logger = Logger(subsystem: "MiBar", category: "LocalConfigStore")
    /// 测试时注入独立 UserDefaults suite；生产环境使用 standard。
    static var defaultsForTesting: UserDefaults?
    private static var defaults: UserDefaults { defaultsForTesting ?? .standard }
    private static let tokenAccount = "device-token"
    private static let legacyTokenKey = "deviceToken"
    private static let modelKey = "deviceModel"
    private static let storageWarningKey = "pendingStorageWarning"
    static let storageWarningDidChange = Notification.Name("MiBar.StorageWarningDidChange")
    /// 本机密钥在 UserDefaults 中的键前缀（仅存在于应用沙盒容器，不参与偏好同步）。
    private static let localSecretPrefix = "localSecret."

    /// 本机存储迁移或写入失败时展示给用户的提示类型。
    enum StorageWarning: String, Sendable {
        case secretMigrationFailed
        case secretSaveFailed

        var message: String {
            switch self {
            case .secretMigrationFailed:
                return String(localized: "旧版本机密钥迁移失败，当前会话仍可使用；请重启应用重试。")
            case .secretSaveFailed:
                return String(localized: "无法将密钥保存到本机存储，重启后需要重新配置。")
            }
        }
    }

    private static func reportStorageWarning(_ warning: StorageWarning) {
        defaults.set(warning.rawValue, forKey: storageWarningKey)
        NotificationCenter.default.post(name: storageWarningDidChange, object: warning.rawValue)
    }

    static func currentStorageWarning() -> StorageWarning? {
        guard let raw = defaults.string(forKey: storageWarningKey) else { return nil }
        guard let warning = StorageWarning(rawValue: raw) else {
            // 清理旧版本遗留的 keychain* 告警值，避免升级后展示过期提示。
            defaults.removeObject(forKey: storageWarningKey)
            return nil
        }
        return warning
    }

    static func clearStorageWarning() {
        defaults.removeObject(forKey: storageWarningKey)
        NotificationCenter.default.post(name: storageWarningDidChange, object: nil)
    }

    /// 读取保存在本机的设备 token，并自动迁移旧版明文键。
    static func readToken() -> String? {
        if let legacyToken = defaults.string(forKey: legacyTokenKey),
           !legacyToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            saveLocalSecret(legacyToken)
            defaults.removeObject(forKey: legacyTokenKey)
            Self.logger.info("🔐 [Storage] 已将旧版 UserDefaults Token 迁移到本机密钥存储")
            return legacyToken
        }
        if let local = readLocalSecret(), !local.isEmpty {
            return local
        }
        return migrateLegacyKeychainSecret(account: tokenAccount)
    }

    /// 新增或更新本机存储中的设备 token。
    @discardableResult
    static func saveToken(_ token: String) -> Bool {
        let normalized = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else {
            deleteToken()
            return true
        }
        let saved = saveLocalSecret(normalized)
        if saved {
            defaults.removeObject(forKey: legacyTokenKey)
        }
        return saved
    }

    /// 删除本机存储及旧版偏好中的设备 token。
    static func deleteToken() {
        deleteLocalSecret()
        defaults.removeObject(forKey: legacyTokenKey)
    }

    /// 读取本机存储中的密钥；条目不存在时返回 nil。
    private static func readLocalSecret(account: String = tokenAccount) -> String? {
        guard let value = defaults.string(forKey: localSecretPrefix + account),
              !value.isEmpty else {
            return nil
        }
        return value
    }

    /// 写入本机存储中的密钥。
    @discardableResult
    private static func saveLocalSecret(_ secret: String, account: String = tokenAccount) -> Bool {
        defaults.set(secret, forKey: localSecretPrefix + account)
        return true
    }

    /// 删除本机存储中的密钥。
    private static func deleteLocalSecret(account: String = tokenAccount) {
        defaults.removeObject(forKey: localSecretPrefix + account)
    }

    // MARK: - 旧版系统钥匙串一次性迁移

    /// 2.2.x 及更早版本把 Token / BindKey 存在登录钥匙串中的服务名。
    private static let legacyKeychainService = "com.lujinping.MiBar"
    /// 本次启动中已尝试读取过的旧钥匙串条目，避免用户拒绝授权后同一会话内反复弹窗。
    private static var legacyKeychainAttemptedAccounts: Set<String> = []

    /// 尝试从旧版系统钥匙串迁移一条密钥到本机存储。
    /// 迁移成功后立即删除旧钥匙串条目，后续启动不再访问钥匙串；条目不存在或用户拒绝授权时返回 nil。
    private static func migrateLegacyKeychainSecret(account: String) -> String? {
        guard !legacyKeychainAttemptedAccounts.contains(account) else { return nil }
        legacyKeychainAttemptedAccounts.insert(account)

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: legacyKeychainService,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess,
              let data = item as? Data,
              let value = String(data: data, encoding: .utf8),
              !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            if status != errSecItemNotFound {
                Self.logger.info("ℹ️ [Storage] 未能读取旧版钥匙串条目 [account: \(account, privacy: .public)]，OSStatus=\(status)")
            }
            return nil
        }

        saveLocalSecret(value, account: account)
        let deleteQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: legacyKeychainService,
            kSecAttrAccount as String: account,
        ]
        let deleteStatus = SecItemDelete(deleteQuery as CFDictionary)
        Self.logger.info("🔐 [Storage] 已从旧版钥匙串迁移密钥到本机存储 [account: \(account, privacy: .public)]，旧条目清理状态=\(deleteStatus)")
        return value
    }

    // MARK: - 多台灯存储

    private static let lampCollectionKey = "lampCollection.v1"
    private static let lampTokenAccountPrefix = "device-token."
    private static let lampFallbackTokenPrefix = "deviceToken."

    /// 读取指定台灯独立保存的 Token（兼容迁移旧版明文键）。
    static func readToken(for lampID: UUID) -> String? {
        let account = lampTokenAccountPrefix + lampID.uuidString
        let fallbackKey = lampFallbackTokenPrefix + lampID.uuidString
        if let token = readLocalSecret(account: account), !token.isEmpty {
            return token
        }
        if let fallback = defaults.string(forKey: fallbackKey),
           !fallback.isEmpty {
            saveLocalSecret(fallback, account: account)
            defaults.removeObject(forKey: fallbackKey)
            Self.logger.info("🔐 [Storage] 已将台灯旧版明文 Token 迁移到本机密钥存储")
            return fallback
        }
        if let migrated = migrateLegacyKeychainSecret(account: account), !migrated.isEmpty {
            return migrated
        }
        return nil
    }

    /// 保存指定台灯的 Token。
    @discardableResult
    static func saveToken(_ token: String, for lampID: UUID) -> Bool {
        let normalized = token.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let account = lampTokenAccountPrefix + lampID.uuidString
        let fallbackKey = lampFallbackTokenPrefix + lampID.uuidString
        guard !normalized.isEmpty else {
            deleteToken(for: lampID)
            return true
        }
        let saved = saveLocalSecret(normalized, account: account)
        if saved {
            defaults.removeObject(forKey: fallbackKey)
        }
        return saved
    }

    /// 删除指定台灯独立保存的 Token。
    static func deleteToken(for lampID: UUID) {
        let account = lampTokenAccountPrefix + lampID.uuidString
        deleteLocalSecret(account: account)
        defaults.removeObject(forKey: lampFallbackTokenPrefix + lampID.uuidString)
    }

    /// 读取多台灯集合配置（非敏感字段）。
    static func readLampCollection() -> LampCollection? {
        guard let data = defaults.data(forKey: lampCollectionKey) else { return nil }
        return try? JSONDecoder().decode(LampCollection.self, from: data)
    }

    /// 保存多台灯集合配置。
    static func saveLampCollection(_ collection: LampCollection) {
        if let data = try? JSONEncoder().encode(collection) {
            defaults.set(data, forKey: lampCollectionKey)
        }
    }

    /// 清理旧版单台灯遗留的本地配置与 Token（完成迁移后调用）。
    static func deleteLegacyDeviceConfig() {
        defaults.removeObject(forKey: "deviceHost")
        defaults.removeObject(forKey: modelKey)
        defaults.removeObject(forKey: legacyTokenKey)
        deleteLocalSecret()
    }

    /// 读取已识别台灯型号标识。
    static func readDeviceModel() -> String {
        defaults.string(forKey: modelKey) ?? ""
    }

    /// 保存已识别台灯型号标识。
    static func saveDeviceModel(_ model: String) {
        let normalized = model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if normalized.isEmpty {
            defaults.removeObject(forKey: modelKey)
        } else {
            defaults.set(normalized, forKey: modelKey)
        }
    }

    /// 删除已保存的台灯型号标识。
    static func deleteDeviceModel() {
        defaults.removeObject(forKey: modelKey)
    }

    // MARK: - 温湿度计 BindKey（本机存储）

    private static let thermometerConfigKey = "thermometerConfig"
    private static let thermometerBindKeyAccountPrefix = "thermometer-bindkey."
    private static let legacyThermometerBindKeyFallbackPrefix = "thermometerBindKey."

    /// 规范化用于本机密钥 account 的 MAC（12 位大写）；无效时返回空字符串。
    private static func thermometerBindKeyAccount(mac: String) -> String {
        let normalized = mac.normalizedMACAddress
        guard normalized.count == 12 else { return "" }
        return thermometerBindKeyAccountPrefix + normalized
    }

    /// 读取指定温湿度计 BindKey（兼容迁移旧版明文键）。
    static func readThermometerBindKey(for mac: String) -> String {
        let normalizedMAC = mac.normalizedMACAddress
        guard normalizedMAC.count == 12 else { return "" }
        let account = thermometerBindKeyAccountPrefix + normalizedMAC
        let legacyFallbackKey = legacyThermometerBindKeyFallbackPrefix + normalizedMAC
        if let value = readLocalSecret(account: account), !value.isEmpty {
            return value
        }
        if let fallback = defaults.string(forKey: legacyFallbackKey),
           !fallback.isEmpty {
            saveLocalSecret(fallback, account: account)
            defaults.removeObject(forKey: legacyFallbackKey)
            Self.logger.info("🔐 [Storage] 已将温湿度计旧版明文 BindKey 迁移到本机密钥存储 [MAC: \(normalizedMAC, privacy: .public)]")
            return fallback
        }
        if let migrated = migrateLegacyKeychainSecret(account: account) {
            return migrated
        }
        return ""
    }

    /// 保存指定温湿度计 BindKey。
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
        let saved = saveLocalSecret(normalized, account: account)
        if saved {
            defaults.removeObject(forKey: legacyFallbackKey)
        }
        return saved
    }

    /// 删除指定温湿度计 BindKey。
    static func deleteThermometerBindKey(for mac: String) {
        let normalizedMAC = mac.normalizedMACAddress
        guard normalizedMAC.count == 12 else { return }
        let account = thermometerBindKeyAccountPrefix + normalizedMAC
        deleteLocalSecret(account: account)
        defaults.removeObject(forKey: legacyThermometerBindKeyFallbackPrefix + normalizedMAC)
    }

    /// 将配置中的 BindKey 落盘到本机存储。返回是否全部成功。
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

    /// 从本机存储为配置补全 BindKey（内存态）。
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

    /// 读取保存在本地的温湿度计配置（含旧版明文 BindKey 自动迁移到本机存储）。
    static func readThermometerConfig() -> ThermometerConfiguration {
        guard let data = defaults.data(forKey: thermometerConfigKey) else {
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
                    // 将旧明文值合并进内存（供本次会话使用）；本机存储已有值仍以本机存储为准。
                    for pair in legacyPairs {
                        if let idx = hydrated.devices.firstIndex(where: { $0.normalizedMAC == pair.mac }),
                           hydrated.devices[idx].bindKey.isEmpty {
                            hydrated.devices[idx].bindKey = pair.key
                        }
                    }
                    hydrated = hydrateThermometerBindKeys(hydrated)
                    if allPersisted {
                        // 仅在本机存储写入全部成功后重写为无密钥 plist，清除旧明文。
                        saveThermometerConfig(hydrated)
                        Self.logger.info("🔐 [Storage] 已将旧版温湿度计 BindKey 迁移到本机存储并清除明文")
                    } else {
                        // 本机存储写入失败：保留内存值供本次会话使用，但绝不重写旧 plist（避免再次写入/破坏明文）。
                        reportStorageWarning(.secretMigrationFailed)
                        Self.logger.error("❌ [Storage] 部分温湿度计 BindKey 迁移到本机存储失败；本次会话保留内存值，旧版明文文件暂不改写以便下次重试")
                    }
                    return hydrated
                }
            }

            // 无旧版明文需要迁移；正常从本机存储补全后返回（plist 已是无密钥格式）。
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
                Self.logger.info("🔐 [Storage] 已将旧版温湿度计 BindKey 迁移到本机存储并清除明文")
            } else {
                // 本机存储写入失败：保留内存中的 bindKey 供本次会话使用。
                // 不重写旧版 plist（避免任何明文再次写入的风险），下次启动可重试迁移。
                reportStorageWarning(.secretMigrationFailed)
                Self.logger.error("❌ [Storage] 部分温湿度计 BindKey 迁移到本机存储失败；本次会话保留内存值，旧版明文文件暂不改写以便下次重试")
                return migrated
            }
            return hydrateThermometerBindKeys(migrated)
        }

        return ThermometerConfiguration()
    }

    /// 保存温湿度计配置（BindKey 仅写入本机存储，plist 不含 bindKey）。返回 BindKey 是否全部落盘成功。
    @discardableResult
    static func saveThermometerConfig(_ config: ThermometerConfiguration) -> Bool {
        // 先把 bindKey 落本机存储；失败时仍保存无密钥配置骨架，避免明文落盘。
        let bindKeyPersisted = persistThermometerBindKeys(from: config)
        if !bindKeyPersisted {
            reportStorageWarning(.secretSaveFailed)
            Self.logger.error("❌ [Storage] 保存温湿度计配置时部分 BindKey 未能写入本机存储；配置骨架将以无明文形式保存")
        }
        guard let data = try? JSONEncoder().encode(config) else {
            reportStorageWarning(.secretSaveFailed)
            return false
        }
        defaults.set(data, forKey: thermometerConfigKey)
        return bindKeyPersisted
    }

    /// 删除温湿度计配置及其对应的本机存储 BindKey。
    static func deleteThermometerConfig() {
        // 先读出现有配置以枚举需要删除的本机存储条目。
        if let data = defaults.data(forKey: thermometerConfigKey) {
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
        defaults.removeObject(forKey: thermometerConfigKey)
    }

    private static let hotKeyShortcutKey = "globalHotKeyShortcut"

    /// 读取用户自定义的全局快捷键，未配置时返回默认值 ⌥⌘L。
    static func readHotKeyShortcut() -> HotKeyShortcut {
        guard let data = defaults.data(forKey: hotKeyShortcutKey),
              let shortcut = try? JSONDecoder().decode(HotKeyShortcut.self, from: data) else {
            return .default
        }
        return shortcut
    }

    /// 保存用户自定义的全局快捷键。
    static func saveHotKeyShortcut(_ shortcut: HotKeyShortcut) {
        if let data = try? JSONEncoder().encode(shortcut) {
            defaults.set(data, forKey: hotKeyShortcutKey)
        }
    }

    private static let menuBarPreferencesKey = "menuBarPreferences"

    /// 读取菜单栏显示偏好（图标样式、配色、摘要格式、延时倒计时），缺失字段使用默认值。
    static func readMenuBarPreferences() -> MenuBarPreferences {
        guard let data = defaults.data(forKey: menuBarPreferencesKey),
              let preferences = try? JSONDecoder().decode(MenuBarPreferences.self, from: data) else {
            return MenuBarPreferences()
        }
        return preferences
    }

    /// 保存菜单栏显示偏好。
    static func saveMenuBarPreferences(_ preferences: MenuBarPreferences) {
        if let data = try? JSONEncoder().encode(preferences) {
            defaults.set(data, forKey: menuBarPreferencesKey)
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

    /// 读取已缓存的米家账号温湿度计凭据列表（BindKey 从本机存储补全，兼容旧版明文迁移）。
    static func readCachedCloudThermometers() -> [CloudThermometerRecord] {
        guard let data = defaults.data(forKey: cloudThermometersKey) else {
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
                // 将旧明文值合并进内存（供本次会话使用）；本机存储已有值仍以本机存储为准。
                for pair in legacyPairs {
                    if let idx = hydrated.firstIndex(where: { $0.normalizedMAC == pair.mac }),
                       hydrated[idx].bindKey.isEmpty {
                        hydrated[idx].bindKey = pair.key
                    }
                }
                hydrated = hydrateCloudThermometerBindKeys(hydrated)
                if allPersisted {
                    // 仅在本机存储写入全部成功后重写为无密钥 plist，清除旧明文。
                    saveCachedCloudThermometers(hydrated)
                    Self.logger.info("🔐 [Storage] 已将旧版云端温湿度计 BindKey 缓存迁移到本机存储并清除明文")
                } else {
                    // 本机存储写入失败：保留内存值供本次会话使用，不重写旧 plist 以便下次重试。
                    Self.logger.error("❌ [Storage] 部分云端温湿度计 BindKey 迁移到本机存储失败；本次会话保留内存值，旧版明文文件暂不改写以便下次重试")
                }
                return hydrated
            }
            // 无旧版明文需要迁移：plist 已是无密钥格式，仅从本机存储补全内存值。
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
            Self.logger.info("🔐 [Storage] 已将旧版云端温湿度计 BindKey 缓存迁移到本机存储并清除明文")
        } else {
            Self.logger.error("❌ [Storage] 部分云端温湿度计 BindKey 迁移到本机存储失败；本次会话保留内存值，旧版明文文件暂不改写以便下次重试")
        }
        return hydrateCloudThermometerBindKeys(migrated)
    }

    /// 保存米家账号温湿度计凭据缓存（BindKey 仅写入本机存储，plist 不含 bindKey）。
    static func saveCachedCloudThermometers(_ records: [CloudThermometerRecord]) {
        let persisted = persistCloudThermometerBindKeys(from: records)
        if !persisted {
            Self.logger.error("❌ [Storage] 保存云端温湿度计缓存时部分 BindKey 未能写入本机存储；缓存将以无明文形式保存")
        }
        if let data = try? JSONEncoder().encode(records) {
            defaults.set(data, forKey: cloudThermometersKey)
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
