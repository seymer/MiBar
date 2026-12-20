import Foundation
import os.log

private nonisolated let specLogger = Logger(subsystem: "MiBar", category: "MiIOSpec")

/// MIoT 规格解析与缓存相关错误。
nonisolated enum MiIOSpecError: LocalizedError, Sendable {
    case httpFailure(Int)
    case invalidResponse(String)
    case modelNotFound(String)
    case unsupportedDevice(String)

    var errorDescription: String? {
        switch self {
        case let .httpFailure(status):
            return String(localized: "MIoT 规格服务请求失败（HTTP \(status)）")
        case let .invalidResponse(message):
            return String(localized: "MIoT 规格解析失败：\(message)")
        case let .modelNotFound(model):
            return String(localized: "MIoT 规格库中未找到型号 \(model)")
        case let .unsupportedDevice(model):
            return String(localized: "型号 \(model) 不是受支持的灯具")
        }
    }
}

/// 一次规格解析的结果。
nonisolated struct MiIOSpecResolvedProfile: Sendable, Equatable {
    let model: String
    let type: String?
    let profile: LightProfile
    let fromCache: Bool
}

// MARK: - 缓存条目

nonisolated struct MiIOSpecCachedProfile: Codable, Sendable {
    let type: String?
    let profile: LightProfile
    let resolvedAt: Date
}

nonisolated struct MiIOSpecCachedInstances: Codable, Sendable {
    let fetchedAt: Date
    let modelToType: [String: String]
}

// MARK: - 本地缓存

/// MIoT 规格本地缓存（Application Support/MiBar），线程安全。
/// profile 文件较小会立即加载；instances 索引（约 2MB）在首次使用时再读取。
nonisolated final class MiIOSpecCache: @unchecked Sendable {
    static let shared = MiIOSpecCache()

    private let directory: URL
    private let profilesURL: URL
    private let instancesURL: URL
    private let lock = NSLock()
    private var profiles: [String: MiIOSpecCachedProfile]
    private var instances: MiIOSpecCachedInstances?
    private var didLoadInstances = false

    init(directory: URL? = nil) {
        let base = directory ?? Self.defaultDirectory()
        let profilesFile = base.appendingPathComponent("miot-spec-profiles.json")
        let instancesFile = base.appendingPathComponent("miot-spec-instances.json")
        self.directory = base
        self.profilesURL = profilesFile
        self.instancesURL = instancesFile
        self.profiles = Self.load([String: MiIOSpecCachedProfile].self, from: profilesFile) ?? [:]
        self.instances = nil
    }

    private static func defaultDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("MiBar", isDirectory: true)
    }

    /// 读取缓存的通用 profile；传入 `maxAge` 时忽略过期条目。
    func cachedProfile(for model: String, maxAge: TimeInterval? = nil) -> LightProfile? {
        cachedProfileEntry(for: model, maxAge: maxAge)?.profile
    }

    /// 读取缓存条目（含解析时间与规格 type），用于离线回退。
    func cachedProfileEntry(for model: String, maxAge: TimeInterval? = nil) -> MiIOSpecCachedProfile? {
        let key = LightHardwareModel.normalize(model)
        guard !key.isEmpty else { return nil }
        lock.lock()
        defer { lock.unlock() }
        guard let entry = profiles[key] else { return nil }
        if let maxAge, Date().timeIntervalSince(entry.resolvedAt) > maxAge { return nil }
        return entry
    }

    /// 保存型号对应的通用 profile 到内存与磁盘。
    func saveProfile(_ profile: LightProfile, type: String?, for model: String) {
        let key = LightHardwareModel.normalize(model)
        guard !key.isEmpty else { return }
        let entry = MiIOSpecCachedProfile(type: type, profile: profile, resolvedAt: Date())
        lock.lock()
        profiles[key] = entry
        let snapshot = profiles
        lock.unlock()
        Self.write(snapshot, to: profilesURL, directory: directory)
    }

    /// 读取 model → type 映射；`maxAge` 控制是否忽略过期缓存。
    func cachedType(for model: String, maxAge: TimeInterval? = nil) -> String? {
        let key = LightHardwareModel.normalize(model)
        guard !key.isEmpty else { return nil }
        lock.lock()
        loadInstancesLocked()
        let entry = instances
        lock.unlock()
        guard let entry else { return nil }
        if let maxAge, Date().timeIntervalSince(entry.fetchedAt) > maxAge { return nil }
        return entry.modelToType[key]
    }

    /// 保存 instances 索引映射。
    func saveInstances(_ map: [String: String]) {
        var normalized: [String: String] = [:]
        for (key, value) in map {
            let normalizedKey = LightHardwareModel.normalize(key)
            guard !normalizedKey.isEmpty, !value.isEmpty else { continue }
            normalized[normalizedKey] = value
        }
        let entry = MiIOSpecCachedInstances(fetchedAt: Date(), modelToType: normalized)
        lock.lock()
        instances = entry
        didLoadInstances = true
        lock.unlock()
        Self.write(entry, to: instancesURL, directory: directory)
    }

    private func loadInstancesLocked() {
        guard !didLoadInstances else { return }
        didLoadInstances = true
        instances = Self.load(MiIOSpecCachedInstances.self, from: instancesURL)
    }

    private static func load<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            specLogger.warning("⚠️ [MiIOSpec] 缓存读取失败: \(url.lastPathComponent, privacy: .public), \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    private static func write<T: Encodable>(_ value: T, to url: URL, directory: URL) {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(value)
            try data.write(to: url, options: .atomic)
        } catch {
            specLogger.warning("⚠️ [MiIOSpec] 缓存写入失败: \(url.lastPathComponent, privacy: .public), \(error.localizedDescription, privacy: .public)")
        }
    }
}

// MARK: - MIoT 规格模型

/// instances 索引条目（model → type）。
nonisolated struct MiIOSpecInstanceSummary: Decodable, Sendable {
    let type: String
    let model: String
}

/// instances 接口返回结构：`{"instances":[...]}`。
private nonisolated struct MiIOSpecInstancesEnvelope: Decodable, Sendable {
    let instances: [MiIOSpecLossy<MiIOSpecInstanceSummary>]
}

/// 容错解码包装：单个条目解析失败时跳过，不影响整体规格。
nonisolated struct MiIOSpecLossy<Value: Decodable & Sendable>: Decodable, Sendable {
    let value: Value?

    init(from decoder: Decoder) throws {
        value = try? Value(from: decoder)
    }
}

/// MIoT 实例规格。
nonisolated struct MiIOSpecInstance: Decodable, Sendable {
    let type: String?
    let description: String?
    let services: [MiIOSpecServiceNode]

    private enum CodingKeys: String, CodingKey {
        case type, description, services
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        type = try? container.decodeIfPresent(String.self, forKey: .type)
        description = try? container.decodeIfPresent(String.self, forKey: .description)
        let raw = (try? container.decode([MiIOSpecLossy<MiIOSpecServiceNode>].self, forKey: .services)) ?? []
        services = raw.compactMap(\.value)
    }
}

/// MIoT 服务节点（如 light、delay）。
nonisolated struct MiIOSpecServiceNode: Decodable, Sendable {
    let iid: Int
    let type: String
    let description: String?
    let properties: [MiIOSpecPropertyNode]?
    let actions: [MiIOSpecActionNode]?

    private enum CodingKeys: String, CodingKey {
        case iid, type, description, properties, actions
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        iid = try container.decode(Int.self, forKey: .iid)
        type = try container.decode(String.self, forKey: .type)
        description = try? container.decodeIfPresent(String.self, forKey: .description)
        properties = (try? container.decodeIfPresent([MiIOSpecLossy<MiIOSpecPropertyNode>].self, forKey: .properties))?
            .compactMap(\.value)
        actions = (try? container.decodeIfPresent([MiIOSpecLossy<MiIOSpecActionNode>].self, forKey: .actions))?
            .compactMap(\.value)
    }
}

/// MIoT 属性节点。
nonisolated struct MiIOSpecPropertyNode: Decodable, Sendable {
    let iid: Int
    let type: String
    let description: String?
    let format: String?
    let access: [String]?
    let valueRange: [Double]?
    let valueList: [MiIOSpecValueNode]?
    let comment: String?

    private enum CodingKeys: String, CodingKey {
        case iid, type, description, format, access, comment
        case valueRange = "value-range"
        case valueList = "value-list"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        iid = try container.decode(Int.self, forKey: .iid)
        type = try container.decode(String.self, forKey: .type)
        description = try? container.decodeIfPresent(String.self, forKey: .description)
        format = try? container.decodeIfPresent(String.self, forKey: .format)
        access = try? container.decodeIfPresent([String].self, forKey: .access)
        comment = try? container.decodeIfPresent(String.self, forKey: .comment)
        // value-range 可能是整数或浮点（如渐变时间 0.5 步进），统一按 Double 解码。
        valueRange = try? container.decodeIfPresent([Double].self, forKey: .valueRange)
        if let rawList = try? container.decodeIfPresent([MiIOSpecLossy<MiIOSpecValueNode>].self, forKey: .valueList) {
            valueList = rawList.compactMap(\.value)
        } else {
            valueList = nil
        }
    }
}

/// MIoT 枚举值条目（value-list）。
nonisolated struct MiIOSpecValueNode: Decodable, Sendable {
    let value: Int
    let description: String?
    let comment: String?

    private enum CodingKeys: String, CodingKey {
        case value, description, comment
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let intValue = try? container.decode(Int.self, forKey: .value) {
            value = intValue
        } else if let stringValue = try? container.decode(String.self, forKey: .value), let parsed = Int(stringValue) {
            value = parsed
        } else if let doubleValue = try? container.decode(Double.self, forKey: .value) {
            value = Int(doubleValue)
        } else {
            throw DecodingError.dataCorruptedError(
                forKey: .value,
                in: container,
                debugDescription: String(localized: "无效的模式值")
            )
        }
        description = try? container.decodeIfPresent(String.self, forKey: .description)
        comment = try? container.decodeIfPresent(String.self, forKey: .comment)
    }

    /// 展示标题：优先使用中文注释 comment，其次 description。
    var displayTitle: String? {
        if let comment = comment?.trimmingCharacters(in: .whitespacesAndNewlines), !comment.isEmpty {
            return comment
        }
        if let description = description?.trimmingCharacters(in: .whitespacesAndNewlines), !description.isEmpty {
            return description
        }
        return nil
    }
}

/// MIoT 动作节点。
nonisolated struct MiIOSpecActionNode: Decodable, Sendable {
    let iid: Int
    let type: String
    let description: String?

    private enum CodingKeys: String, CodingKey {
        case iid, type, description
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        iid = try container.decode(Int.self, forKey: .iid)
        type = try container.decode(String.self, forKey: .type)
        description = try? container.decodeIfPresent(String.self, forKey: .description)
    }
}

// MARK: - 纯逻辑解析器

/// 将 MIoT 规格 JSON 解析为通用 `LightProfile`（无网络、无状态，便于单元测试）。
nonisolated enum MiIOSpecParser {
    /// 解析 instances 索引（model → type）；兼容 `{"instances":[...]}` 包裹与裸数组两种结构。
    static func parseInstances(from data: Data) throws -> [String: String] {
        let decoder = JSONDecoder()
        let summaries: [MiIOSpecInstanceSummary]
        if let envelope = try? decoder.decode(MiIOSpecInstancesEnvelope.self, from: data) {
            summaries = envelope.instances.compactMap(\.value)
        } else if let array = try? decoder.decode([MiIOSpecLossy<MiIOSpecInstanceSummary>].self, from: data) {
            summaries = array.compactMap(\.value)
        } else {
            throw MiIOSpecError.invalidResponse(String(localized: "设备索引解析失败"))
        }
        var map: [String: String] = [:]
        for summary in summaries {
            let model = LightHardwareModel.normalize(summary.model)
            let type = summary.type.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !model.isEmpty, !type.isEmpty else { continue }
            map[model] = type
        }
        return map
    }

    /// 从 MIoT 实例规格 JSON 解析通用 LightProfile；不是灯具或缺少基础属性时返回 nil。
    static func parseProfile(from data: Data, model: String) throws -> LightProfile? {
        let instance: MiIOSpecInstance
        do {
            instance = try JSONDecoder().decode(MiIOSpecInstance.self, from: data)
        } catch {
            throw MiIOSpecError.invalidResponse(String(localized: "规格 JSON 解析失败"))
        }
        return parseProfile(from: instance, model: model)
    }

    /// 解析 URN 第 4 段名称，如 `urn:miot-spec-v2:service:light:...` → `light`。
    static func urnName(from type: String) -> String? {
        let parts = type.split(separator: ":")
        guard parts.count >= 4, parts[0] == "urn", parts[1] == "miot-spec-v2" else { return nil }
        return String(parts[3])
    }

    /// 从已解码的规格实例生成通用 profile。
    static func parseProfile(from instance: MiIOSpecInstance, model: String) -> LightProfile? {
        guard let lightService = instance.services.first(where: { urnName(from: $0.type) == "light" }) else {
            return nil
        }
        let properties = lightService.properties ?? []
        func property(_ name: String) -> MiIOSpecPropertyNode? {
            properties.first(where: { urnName(from: $0.type) == name })
        }
        guard let on = property("on"),
              let brightness = property("brightness"),
              let colorTemperature = property("color-temperature") else {
            return nil
        }

        let temperatureRange = parseRange(colorTemperature.valueRange, fallback: 2_700...6_500)
        let modeProperty = property("mode")
        let modes = parseModes(modeProperty)
        let freeModeValue = modes.first(where: { $0.id == 0 || isFreeModeTitle($0.title) })?.id

        let delay: LightDelayCapability? = {
            guard let delayService = instance.services.first(where: { urnName(from: $0.type) == "delay" }) else {
                return nil
            }
            let delayProperties = delayService.properties ?? []
            func delayProperty(_ name: String) -> MiIOSpecPropertyNode? {
                delayProperties.first(where: { urnName(from: $0.type) == name })
            }
            guard let enable = delayProperty("delay"), let time = delayProperty("delay-time") else {
                return nil
            }
            let remain = delayProperty("delay-remain-time")
            return LightDelayCapability(
                enableSiid: delayService.iid,
                enablePiid: enable.iid,
                timeSiid: delayService.iid,
                timePiid: time.iid,
                remainSiid: remain == nil ? nil : delayService.iid,
                remainPiid: remain?.iid
            )
        }()

        let actions: [LightDeviceAction] = (lightService.actions ?? [])
            .filter { urnName(from: $0.type) == "toggle" }
            .prefix(1)
            .map { LightDeviceAction(id: "toggle", siid: lightService.iid, aiid: $0.iid) }

        return LightProfile(
            colorTemperatureRange: temperatureRange,
            modeSiid: lightService.iid,
            modePiid: modes.isEmpty ? nil : modeProperty?.iid,
            modes: modes,
            freeModeValue: freeModeValue,
            delay: delay,
            actions: actions,
            light: LightBasicCapability(
                siid: lightService.iid,
                powerPiid: on.iid,
                brightnessPiid: brightness.iid,
                temperaturePiid: colorTemperature.iid
            )
        )
    }

    private static func parseRange(_ values: [Double]?, fallback: ClosedRange<Int>) -> ClosedRange<Int> {
        guard let values, values.count >= 2 else { return fallback }
        let lower = Int(values[0].rounded())
        let upper = Int(values[1].rounded())
        guard lower > 0, upper > lower else { return fallback }
        return lower...upper
    }

    private static func parseModes(_ property: MiIOSpecPropertyNode?) -> [LightModeOption] {
        guard let list = property?.valueList, !list.isEmpty else { return [] }
        var seen = Set<Int>()
        var modes: [LightModeOption] = []
        for entry in list {
            guard seen.insert(entry.value).inserted else { continue }
            let title = entry.displayTitle ?? String(localized: "模式 \(entry.value)")
            modes.append(LightModeOption(id: entry.value, title: title))
        }
        return modes.sorted { $0.id < $1.id }
    }

    private static func isFreeModeTitle(_ title: String) -> Bool {
        let lower = title.lowercased()
        return lower.contains("auto") || title.contains("自由") || lower.contains("free")
    }
}

// MARK: - 在线规格服务

/// 在线获取 miot-spec.org 规格并生成通用 `LightProfile`，结果写入本地缓存。
actor MiIOSpecService {
    static let shared = MiIOSpecService()

    static let instancesEndpoint = URL(string: "https://miot-spec.org/miot-spec-v2/instances?status=released")!
    static let instanceEndpoint = URL(string: "https://miot-spec.org/miot-spec-v2/instance")!

    /// instances 索引缓存有效期（7 天）。
    static let instancesMaxAge: TimeInterval = 7 * 24 * 3600
    /// 单个型号 profile 缓存有效期（30 天）。
    static let profileMaxAge: TimeInterval = 30 * 24 * 3600

    private let session: URLSession
    private let cache: MiIOSpecCache
    private let instancesURL: URL
    private let instanceBaseURL: URL
    private var inFlight: [String: Task<MiIOSpecResolvedProfile, Error>] = [:]

    init(
        session: URLSession? = nil,
        cache: MiIOSpecCache = .shared,
        instancesURL: URL = MiIOSpecService.instancesEndpoint,
        instanceBaseURL: URL = MiIOSpecService.instanceEndpoint
    ) {
        self.cache = cache
        self.instancesURL = instancesURL
        self.instanceBaseURL = instanceBaseURL
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 8
            configuration.timeoutIntervalForResource = 15
            configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
            self.session = URLSession(configuration: configuration)
        }
    }

    /// 解析型号对应的通用 profile：优先命中本地缓存，过期时在线更新，网络失败回退过期缓存。
    func resolveProfile(for rawModel: String, forceRefresh: Bool = false) async throws -> MiIOSpecResolvedProfile {
        let model = LightHardwareModel.normalize(rawModel)
        guard !model.isEmpty else {
            throw MiIOSpecError.modelNotFound(rawModel)
        }
        if let existing = inFlight[model] {
            return try await existing.value
        }
        let task = Task { try await self.performResolve(model: model, forceRefresh: forceRefresh) }
        inFlight[model] = task
        defer {
            if inFlight[model] == task { inFlight[model] = nil }
        }
        return try await task.value
    }

    /// 不抛错的便捷入口：解析失败返回 nil。
    func profile(for model: String, forceRefresh: Bool = false) async -> LightProfile? {
        do {
            return try await resolveProfile(for: model, forceRefresh: forceRefresh).profile
        } catch {
            specLogger.warning("⚠️ [MiIOSpec] 解析型号 \(model, privacy: .public) 失败: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    private func performResolve(model: String, forceRefresh: Bool) async throws -> MiIOSpecResolvedProfile {
        let staleEntry = cache.cachedProfileEntry(for: model)
        if !forceRefresh, let entry = staleEntry, Date().timeIntervalSince(entry.resolvedAt) <= Self.profileMaxAge {
            return MiIOSpecResolvedProfile(model: model, type: entry.type, profile: entry.profile, fromCache: true)
        }
        do {
            let type = try await resolveType(for: model, forceRefresh: forceRefresh)
            let instance = try await fetchInstance(type: type)
            guard let profile = MiIOSpecParser.parseProfile(from: instance, model: model) else {
                throw MiIOSpecError.unsupportedDevice(model)
            }
            cache.saveProfile(profile, type: type, for: model)
            specLogger.info("🧩 [MiIOSpec] 已在线解析型号规格: model=\(model, privacy: .public), 模式数=\(profile.modes.count, privacy: .public), 延时=\(profile.supportsDelayOff, privacy: .public)")
            return MiIOSpecResolvedProfile(model: model, type: type, profile: profile, fromCache: false)
        } catch {
            // 离线或接口异常时回退到过期缓存，保证基础控制仍可用。
            if let staleEntry {
                specLogger.warning("⚠️ [MiIOSpec] 在线解析失败，回退过期缓存: model=\(model, privacy: .public), \(error.localizedDescription, privacy: .public)")
                return MiIOSpecResolvedProfile(model: model, type: staleEntry.type, profile: staleEntry.profile, fromCache: true)
            }
            throw error
        }
    }

    private func resolveType(for model: String, forceRefresh: Bool) async throws -> String {
        if !forceRefresh, let cached = cache.cachedType(for: model, maxAge: Self.instancesMaxAge) {
            return cached
        }
        do {
            let map = try await fetchInstances()
            cache.saveInstances(map)
            guard let type = map[model] else {
                throw MiIOSpecError.modelNotFound(model)
            }
            return type
        } catch MiIOSpecError.modelNotFound(let missing) {
            throw MiIOSpecError.modelNotFound(missing)
        } catch {
            if let staleType = cache.cachedType(for: model) {
                specLogger.warning("⚠️ [MiIOSpec] 设备索引在线获取失败，回退过期映射: \(error.localizedDescription, privacy: .public)")
                return staleType
            }
            throw error
        }
    }

    private func fetchInstances() async throws -> [String: String] {
        let data = try await fetchData(from: instancesURL)
        return try MiIOSpecParser.parseInstances(from: data)
    }

    private func fetchInstance(type: String) async throws -> MiIOSpecInstance {
        guard var components = URLComponents(url: instanceBaseURL, resolvingAgainstBaseURL: false) else {
            throw MiIOSpecError.invalidResponse(String(localized: "无效的规格地址"))
        }
        components.queryItems = [URLQueryItem(name: "type", value: type)]
        guard let url = components.url else {
            throw MiIOSpecError.invalidResponse(String(localized: "无效的规格地址"))
        }
        let data = try await fetchData(from: url)
        do {
            return try JSONDecoder().decode(MiIOSpecInstance.self, from: data)
        } catch {
            throw MiIOSpecError.invalidResponse(String(localized: "规格 JSON 解析失败"))
        }
    }

    private func fetchData(from url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("MiBar", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw MiIOSpecError.invalidResponse("缺少 HTTP 状态")
        }
        guard (200..<300).contains(httpResponse.statusCode) else {
            throw MiIOSpecError.httpFailure(httpResponse.statusCode)
        }
        return data
    }
}
