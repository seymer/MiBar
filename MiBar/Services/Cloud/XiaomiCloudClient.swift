import Foundation
import OSLog

nonisolated enum XiaomiCloudError: LocalizedError, Sendable {
    case invalidResponse(String)
    case httpFailure(Int)
    case qrExpired
    case loginCancelled
    case missingServiceToken
    case deviceNotFound
    case untrustedServerURL

    /// 返回适合界面展示的小米云错误说明。
    var errorDescription: String? {
        switch self {
        case let .invalidResponse(message):
            return String(localized: "小米云响应异常：\(message)")
        case let .httpFailure(status):
            return String(localized: "小米云请求失败（HTTP \(status)）")
        case .qrExpired:
            return String(localized: "二维码已过期，请重新扫码")
        case .loginCancelled:
            return String(localized: "扫码登录已取消")
        case .missingServiceToken:
            return String(localized: "小米云没有返回登录凭据")
        case .deviceNotFound:
            return String(localized: "账号中没有找到灯具或温湿度计设备")
        case .untrustedServerURL:
            return String(localized: "服务器返回了不受信任的地址，已拒绝继续")
        }
    }
}

actor XiaomiCloudClient {
    private static let loginEndpoint = URL(string: "https://account.xiaomi.com/longPolling/loginUrl")!
    private static let logger = Logger(subsystem: "com.extrastu.mibar", category: "XiaomiCloud")
    private let session: URLSession
    private let ownsSession: Bool
    private let deviceListEndpoint: URL
    private let userAgent: String

    /// 创建只在内存中保存 Cookie 和登录会话的客户端，并允许测试注入会话和设备端点。
    init(
        session injectedSession: URLSession? = nil,
        deviceListEndpoint: URL = URL(string: "https://api.io.mi.com/app/home/device_list")!
    ) {
        self.deviceListEndpoint = deviceListEndpoint
        if let injectedSession {
            session = injectedSession
            ownsSession = false
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.httpShouldSetCookies = true
            configuration.httpCookieAcceptPolicy = .always
            configuration.timeoutIntervalForRequest = 25
            session = URLSession(configuration: configuration)
            ownsSession = true
        }
        userAgent = Self.makeUserAgent()
    }

    /// 查询 BeaconKey 的请求体。
    private struct BeaconKeyRequest: Encodable {
        let did: String
        let pdid: Int
    }

    /// 使用 JSONEncoder 生成请求体，避免 did 等字段中的特殊字符破坏手工拼接的 JSON。
    private static func encodedJSONString<T: Encodable>(_ value: T) throws -> String {
        do {
            let data = try JSONEncoder().encode(value)
            guard let text = String(data: data, encoding: .utf8) else {
                throw XiaomiCloudError.invalidResponse(String(localized: "请求体编码失败"))
            }
            return text
        } catch let error as XiaomiCloudError {
            throw error
        } catch {
            throw XiaomiCloudError.invalidResponse(String(localized: "请求体编码失败"))
        }
    }

    /// 立即中止所有进行中的网络请求并释放临时 URLSession。
    func invalidate() {
        guard ownsSession else { return }
        session.invalidateAndCancel()
    }

    /// 请求二维码图片、登录链接和轮询地址。
    func requestChallenge() async throws -> XiaomiQRChallenge {
        var components = URLComponents(url: Self.loginEndpoint, resolvingAgainstBaseURL: false)!
        components.queryItems = [
            .init(name: "_qrsize", value: "480"),
            .init(name: "qs", value: "%3Fsid%3Dxiaomiio%26_json%3Dtrue"),
            .init(name: "callback", value: "https://sts.api.io.mi.com/sts"),
            .init(name: "_hasLogo", value: "false"),
            .init(name: "sid", value: "xiaomiio"),
            .init(name: "serviceParam", value: ""),
            .init(name: "_locale", value: "en_GB"),
            .init(name: "_dc", value: String(Int(Date().timeIntervalSince1970 * 1_000))),
        ]
        guard let url = components.url else {
            throw XiaomiCloudError.invalidResponse(String(localized: "二维码地址无效"))
        }

        Self.logger.info("二维码申请开始，URL=\(Self.redactedURL(url), privacy: .public)")

        let payload: XiaomiQRPayload = try await guardedJSON(from: url)
        let qrURL = try Self.validatedTrustedURL(payload.qr, context: "qr")
        let loginURL = try Self.validatedTrustedURL(payload.loginURL, context: "login")
        let pollingURL = try Self.validatedTrustedURL(payload.pollingURL, context: "lp")
        let (imageData, response) = try await session.data(from: qrURL)
        try validate(response)
        let timeout = Self.clampedTimeout(payload.timeout)
        Self.logger.info("二维码图片获取成功，host=\(qrURL.host ?? "-", privacy: .public)，bytes=\(imageData.count, privacy: .public)")
        Self.logger.info("登录地址 host=\(loginURL.host ?? "-", privacy: .public)，轮询地址 host=\(pollingURL.host ?? "-", privacy: .public)，timeout=\(Int(timeout), privacy: .public)s")
        return XiaomiQRChallenge(
            imageData: imageData,
            loginURL: loginURL,
            pollingURL: pollingURL,
            timeout: timeout
        )
    }

    /// 等待用户在米家 App 中确认二维码并换取短期云会话。
    func waitForAuthorization(_ challenge: XiaomiQRChallenge) async throws -> XiaomiCloudSession {
        let deadline = Date().addingTimeInterval(challenge.timeout)
        var pollCount = 0
        Self.logger.info("二维码授权轮询开始，URL=\(Self.redactedURL(challenge.pollingURL), privacy: .public)")
        polling: while Date() < deadline {
            try Task.checkCancellation()
            let remaining = deadline.timeIntervalSinceNow
            guard remaining > 0 else { break }
            var request = URLRequest(url: challenge.pollingURL)
            // 小米登录接口是长轮询：连接会保持到用户扫码确认或二维码过期。
            // 如果设置较短超时并反复重连，服务器会在数次重连后对该票据返回 403，
            // 导致用户随后扫码确认也无法登录，因此这里让单次请求覆盖整个有效期。
            request.timeoutInterval = remaining + 5
            let requestStartedAt = Date()
            do {
                let (data, response) = try await session.data(for: request)
                guard let httpResponse = response as? HTTPURLResponse else {
                    throw XiaomiCloudError.invalidResponse(String(localized: "登录轮询缺少 HTTP 状态"))
                }
                pollCount += 1
                let status = httpResponse.statusCode
                let elapsed = Date().timeIntervalSince(requestStartedAt)
                Self.logger.info("授权轮询第 \(pollCount, privacy: .public) 次，HTTP=\(status, privacy: .public)，耗时=\(String(format: "%.1f", elapsed), privacy: .public)s")
                Self.logger.debug("授权轮询响应 body=\(Self.bodyPreview(data), privacy: .public)")
                switch XiaomiQRLoginPolicy.decision(forHTTPStatus: status) {
                case .authorize:
                    let authorization: XiaomiAuthorizationPayload = try decodeGuardedJSON(data)
                    Self.logger.info("授权响应已解析，STS location=\(Self.redactedURL(authorization.location), privacy: .public)")
                    let serviceToken = try await fetchServiceToken(from: authorization.location)
                    Self.logger.info("serviceToken Cookie 获取成功")
                    return XiaomiCloudSession(
                        userID: authorization.userID,
                        ssecurity: authorization.ssecurity,
                        serviceToken: serviceToken
                    )
                case .expired:
                    Self.logger.warning("二维码票据已失效 (HTTP \(status, privacy: .public))，停止轮询")
                    throw XiaomiCloudError.qrExpired
                case let .retry(delaySeconds):
                    guard let wait = XiaomiQRLoginPolicy.clampedRetryDelay(
                        delaySeconds,
                        remaining: deadline.timeIntervalSinceNow
                    ) else { break polling }
                    try await Task.sleep(for: .seconds(wait))
                    continue
                case let .fail(failStatus):
                    throw XiaomiCloudError.httpFailure(failStatus)
                case .cancelled, .propagate:
                    throw XiaomiCloudError.httpFailure(status)
                }
            } catch is CancellationError {
                throw XiaomiCloudError.loginCancelled
            } catch let error as URLError {
                switch XiaomiQRLoginPolicy.decision(forURLError: error.code) {
                case .expired:
                    // 单次长轮询覆盖整个有效期，超时即视为二维码过期。
                    Self.logger.info("授权轮询超时，二维码已过期")
                    break polling
                case .cancelled:
                    throw XiaomiCloudError.loginCancelled
                case let .retry(delaySeconds):
                    // 网络抖动：短暂等待后重试剩余有效期。
                    Self.logger.warning("授权轮询网络异常: \(error.code.rawValue, privacy: .public)")
                    guard let wait = XiaomiQRLoginPolicy.clampedRetryDelay(
                        delaySeconds,
                        remaining: deadline.timeIntervalSinceNow
                    ) else { break polling }
                    try await Task.sleep(for: .seconds(wait))
                default:
                    throw error
                }
            }
        }
        throw XiaomiCloudError.qrExpired
    }

    /// 发送 RC4 加密并签名的米家 API 请求，并解密返回数据。
    private func executeEncryptedCall(
        endpoint: URL,
        plainData: String,
        using cloudSession: XiaomiCloudSession
    ) async throws -> Data {
        let nonce = try XiaomiCloudCrypto.nonce()
        let signedNonce = try XiaomiCloudCrypto.signedNonce(
            ssecurity: cloudSession.ssecurity,
            nonce: nonce
        )

        var plainFields = [("data", plainData)]
        plainFields.append(("rc4_hash__", try XiaomiCloudCrypto.signature(
            url: endpoint,
            signedNonce: signedNonce,
            fields: plainFields
        )))
        var sealedFields: [(String, String)] = []
        for (name, value) in plainFields {
            sealedFields.append((name, try XiaomiCloudCrypto.seal(signedNonce: signedNonce, text: value)))
        }
        let requestSignature = try XiaomiCloudCrypto.signature(
            url: endpoint,
            signedNonce: signedNonce,
            fields: sealedFields
        )

        let requestFields = sealedFields + [
            ("signature", requestSignature),
            ("ssecurity", cloudSession.ssecurity),
            ("_nonce", nonce),
        ]
        guard let body = XiaomiCloudCrypto.formEncodedData(requestFields) else {
            throw XiaomiCloudError.invalidResponse(String(localized: "请求体编码失败"))
        }

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("PROTOCAL-HTTP2", forHTTPHeaderField: "x-xiaomi-protocal-flag-cli")
        request.setValue("ENCRYPT-RC4", forHTTPHeaderField: "MIOT-ENCRYPT-ALGORITHM")
        request.setValue(
            cookieHeader(for: cloudSession),
            forHTTPHeaderField: "Cookie"
        )

        let (data, response) = try await session.data(for: request)
        if let httpResponse = response as? HTTPURLResponse {
            Self.logger.info("云端请求响应，HTTP=\(httpResponse.statusCode, privacy: .public)，endpoint=\(Self.redactedURL(endpoint), privacy: .public)")
        }
        try validate(response)
        guard let encodedResponse = String(data: data, encoding: .utf8) else {
            throw XiaomiCloudError.invalidResponse(String(localized: "响应不是文本"))
        }
        return try XiaomiCloudCrypto.unseal(
            signedNonce: signedNonce,
            text: encodedResponse
        )
    }

    /// 使用已授权会话读取中国大陆区域的设备列表。
    func fetchDevices(using cloudSession: XiaomiCloudSession) async throws -> [XiaomiCloudDevice] {
        let endpoint = deviceListEndpoint
        Self.logger.info("设备列表请求开始，endpoint=\(Self.redactedURL(endpoint), privacy: .public)，userId=\(cloudSession.userID, privacy: .public)")
        let plainData = #"{"getVirtualModel":true,"getHuamiDevices":1,"get_split_device":false,"support_smart_home":true}"#
        let decrypted = try await executeEncryptedCall(endpoint: endpoint, plainData: plainData, using: cloudSession)
        let envelope = try JSONDecoder().decode(XiaomiDeviceListEnvelope.self, from: decrypted)
        let devices = envelope.result?.list ?? []
        Self.logger.info("设备列表解析成功，count=\(devices.count, privacy: .public)")
        return devices
    }

    /// 从米家云端获取指定 BLE 设备的 16 字节 BindKey (BeaconKey)。
    func fetchBeaconKey(did: String, using cloudSession: XiaomiCloudSession) async throws -> String? {
        let endpoint = URL(string: "https://api.io.mi.com/app/v2/device/blt_get_beaconkey")!
        Self.logger.info("☁️ [XiaomiCloud] 正在查询设备 BeaconKey，did=\(did, privacy: .public)")
        let plainData = try Self.encodedJSONString(BeaconKeyRequest(did: did, pdid: 1))
        do {
            let decrypted = try await executeEncryptedCall(endpoint: endpoint, plainData: plainData, using: cloudSession)
            let response = try JSONDecoder().decode(XiaomiBeaconKeyResponse.self, from: decrypted)
            if let key = response.result?.beaconkey, !key.isEmpty {
                Self.logger.info("✅ [XiaomiCloud] 成功获取温湿度计 BeaconKey: \(key.prefix(6))...\(key.suffix(4)) (长度=\(key.count))")
                return key
            } else {
                Self.logger.warning("⚠️ [XiaomiCloud] 云端返回 message=\(response.message ?? "nil", privacy: .public), code=\(response.code ?? -1), 但未包含有效 BeaconKey")
                return nil
            }
        } catch {
            Self.logger.error("❌ [XiaomiCloud] 获取 BeaconKey 发生异常: \(error.localizedDescription, privacy: .public)")
            throw error
        }
    }

    /// 从 STS 跳转结果的临时 Cookie 中读取 serviceToken。
    private func fetchServiceToken(from location: URL) async throws -> String {
        let trustedLocation = try Self.validatedTrustedURL(location, context: "sts-location")
        Self.logger.info("STS 请求开始，URL=\(Self.redactedURL(trustedLocation), privacy: .public)")
        var request = URLRequest(url: trustedLocation)
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let (data, response) = try await session.data(for: request)
        let cookieStorage = session.configuration.httpCookieStorage
        let responseURL = response.url ?? trustedLocation
        // 防御：若服务端重定向到非信任域，不从该域读取凭据。
        if let responseHost = responseURL.host, !Self.isTrustedHost(responseHost) {
            Self.logger.error("❌ [XiaomiCloud] STS 最终跳转到了不受信任主机，已拒绝读取凭据")
            throw XiaomiCloudError.untrustedServerURL
        }
        let scopedCookies = (cookieStorage?.cookies(for: responseURL) ?? [])
            + (responseURL == trustedLocation ? [] : (cookieStorage?.cookies(for: trustedLocation) ?? []))
        if let httpResponse = response as? HTTPURLResponse {
            let cookieNames = scopedCookies.map(\.name).joined(separator: ",")
            Self.logger.info("STS 响应，HTTP=\(httpResponse.statusCode, privacy: .public)，最终 URL=\(Self.redactedURL(responseURL), privacy: .public)，Cookie names=\(cookieNames.isEmpty ? "<none>" : cookieNames, privacy: .public)")
            Self.logger.debug("STS 响应 body=\(Self.bodyPreview(data), privacy: .public)")
        }
        // 仅接受来自小米可信域的 serviceToken Cookie，避免宽松域名 Cookie 被误用。
        let trustedScopedToken = scopedCookies.first(where: { cookie in
            cookie.name == "serviceToken" && !cookie.value.isEmpty && Self.isTrustedCookieDomain(cookie.domain)
        })?.value
        if let token = trustedScopedToken {
            return token
        }
        let trustedGlobalToken = cookieStorage?.cookies?.first(where: { cookie in
            cookie.name == "serviceToken" && !cookie.value.isEmpty && Self.isTrustedCookieDomain(cookie.domain)
        })?.value
        if let token = trustedGlobalToken {
            return token
        }
        try validate(response)
        throw XiaomiCloudError.missingServiceToken
    }

    /// 校验 Cookie 域是否属于小米可信域（支持前导点的域名写法）。
    private static func isTrustedCookieDomain(_ domain: String) -> Bool {
        let normalized = domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return isTrustedHost(normalized)
    }

    /// 请求并解析带有小米 JSON 防劫持前缀的响应。
    private func guardedJSON<T: Decodable & Sendable>(from url: URL) async throws -> T {
        let (data, response) = try await session.data(from: url)
        if let httpResponse = response as? HTTPURLResponse {
            Self.logger.info("JSON 响应，URL=\(Self.redactedURL(url), privacy: .public)，HTTP=\(httpResponse.statusCode, privacy: .public)")
            Self.logger.debug("JSON 响应 body=\(Self.bodyPreview(data), privacy: .public)")
        }
        try validate(response)
        return try decodeGuardedJSON(data)
    }

    /// 去除固定前缀后解码 JSON。
    private func decodeGuardedJSON<T: Decodable & Sendable>(_ data: Data) throws -> T {
        guard var text = String(data: data, encoding: .utf8) else {
            throw XiaomiCloudError.invalidResponse(String(localized: "登录响应不是 UTF-8"))
        }
        text = text.replacingOccurrences(of: "&&&START&&&", with: "")
        guard let cleaned = text.data(using: .utf8) else {
            throw XiaomiCloudError.invalidResponse(String(localized: "登录响应无法转换"))
        }
        do {
            return try JSONDecoder().decode(T.self, from: cleaned)
        } catch {
            Self.logger.error("JSON 解码失败，error=\(error.localizedDescription, privacy: .public)")
            Self.logger.debug("JSON 解码失败 body=\(Self.bodyPreview(data), privacy: .public)")
            throw XiaomiCloudError.invalidResponse(String(localized: "登录字段缺失"))
        }
    }

    /// 验证 URLSession 返回了成功的 HTTP 状态。
    private func validate(_ response: URLResponse) throws {
        guard let httpResponse = response as? HTTPURLResponse else {
            throw XiaomiCloudError.invalidResponse(String(localized: "缺少 HTTP 状态"))
        }
        guard (200..<300).contains(httpResponse.statusCode) else {
            Self.logger.error("HTTP 请求失败，status=\(httpResponse.statusCode, privacy: .public)，URL=\(Self.redactedURL(httpResponse.url), privacy: .public)")
            throw XiaomiCloudError.httpFailure(httpResponse.statusCode)
        }
    }

    /// 仅允许 https 且主机属于小米可信域：
    /// - account.xiaomi.com 及其子域（登录接口实际返回 `c3.account.xiaomi.com` 登录页与 `c3.lp.account.xiaomi.com` 轮询地址）
    /// - mi.com 及其子域（覆盖 sts.api.io.mi.com / api.io.mi.com 等）
    private static func isTrustedHost(_ host: String) -> Bool {
        let lower = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        guard !lower.isEmpty else { return false }
        // 允许 account.xiaomi.com 及其多级子域（必须满足后缀边界）。
        if lower == "account.xiaomi.com" || lower.hasSuffix(".account.xiaomi.com") { return true }
        // 允许 mi.com 及其多级子域。
        if lower == "mi.com" || lower.hasSuffix(".mi.com") { return true }
        return false
    }

    /// UI 侧使用的轻量校验：URL 必须 https 且主机在白名单内。
    static func isTrustedXiaomiURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" else { return false }
        guard let host = url.host, isTrustedHost(host) else { return false }
        return true
    }

    /// 校验服务端返回的 URL：必须 https 且主机在白名单内。
    private static func validatedTrustedURL(_ url: URL, context: String) throws -> URL {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" else {
            Self.logger.error("❌ [XiaomiCloud] 拒绝非 HTTPS \(context, privacy: .public) URL")
            throw XiaomiCloudError.untrustedServerURL
        }
        guard let host = url.host, isTrustedHost(host) else {
            Self.logger.error("❌ [XiaomiCloud] 拒绝不受信任主机的 \(context, privacy: .public) URL host=\(url.host ?? "<nil>", privacy: .public)")
            throw XiaomiCloudError.untrustedServerURL
        }
        return url
    }

    /// 将服务端 timeout 钳制到安全范围，防止恶意服务端让登录无限挂起。
    private static func clampedTimeout(_ raw: TimeInterval?) -> TimeInterval {
        let value = raw ?? 300
        guard value.isFinite else { return 300 }
        return min(600, max(30, value))
    }

    /// 删除 URL 中的查询/片段，仅保留 scheme+host+path，避免票据/签名泄露到日志。
    private static func redactedURL(_ url: URL?) -> String {
        guard let url else { return "<nil>" }
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return url.host ?? "<invalid-url>"
        }
        components.query = nil
        components.fragment = nil
        return components.url?.absoluteString ?? (url.host ?? "<invalid-url>")
    }

    /// 生成有限长度且已脱敏的响应正文预览，便于从 Xcode 控制台判断失败阶段。
    private static func bodyPreview(_ data: Data) -> String {
        guard var text = String(data: data, encoding: .utf8), !text.isEmpty else {
            return data.isEmpty ? "<empty>" : "<non-utf8 bytes=\(data.count)>"
        }
        text = text.replacingOccurrences(of: "[\\r\\n\\t]+", with: " ", options: .regularExpression)

        // 1) 脱敏 URL：仅保留 scheme+host+path，移除 query/fragment。
        let urlPattern = "https?://[^\\s\\\"'<>]+"
        if let regex = try? NSRegularExpression(pattern: urlPattern, options: [.caseInsensitive]) {
            let nsText = text as NSString
            let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
            for match in matches.reversed() {
                let raw = nsText.substring(with: match.range)
                if let url = URL(string: raw) {
                    let redacted = redactedURL(url)
                    text = (text as NSString).replacingCharacters(in: match.range, with: redacted)
                }
            }
        }

        // 2) 脱敏 JSON 字段值（大小写不敏感的敏感 key）。
        let sensitiveJSONKeys = "(?:psecurity|passToken|ssecurity|serviceToken|yetAnotherServiceToken|token|userId|accessToken|refreshToken|authToken|ticket|sign|nonce|code|key|secret|session|security|pwd|password)"
        let jsonPattern = "(\\\"(?:" + sensitiveJSONKeys + ")\\\"\\s*:\\s*)\\\"[^\\\"]*\\\""
        if let regex = try? NSRegularExpression(pattern: jsonPattern, options: [.caseInsensitive]) {
            let range = NSRange(location: 0, length: (text as NSString).length)
            text = regex.stringByReplacingMatches(in: text, range: range, withTemplate: "$1\"<redacted>\"")
        }
        // 数字型 nonce/code 等。
        let jsonNumberPattern = "(\\\"(?:" + sensitiveJSONKeys + ")\\\"\\s*:\\s*)-?[0-9]+"
        if let regex = try? NSRegularExpression(pattern: jsonNumberPattern, options: [.caseInsensitive]) {
            let range = NSRange(location: 0, length: (text as NSString).length)
            text = regex.stringByReplacingMatches(in: text, range: range, withTemplate: "$1<redacted>")
        }

        // 3) 脱敏 query/form 参数（key=value），大小写不敏感。
        let queryPattern = "((?:^|[?&\\s])(?:" + sensitiveJSONKeys + ")=)[^&\\\"'\\s]+"
        if let regex = try? NSRegularExpression(pattern: queryPattern, options: [.caseInsensitive]) {
            let range = NSRange(location: 0, length: (text as NSString).length)
            text = regex.stringByReplacingMatches(in: text, range: range, withTemplate: "$1<redacted>")
        }

        let limit = 1_200
        if text.count > limit {
            return String(text.prefix(limit)) + "…"
        }
        return text
    }

    /// 构造设备列表请求所需的 Cookie 头。
    private func cookieHeader(for cloudSession: XiaomiCloudSession) -> String {
        [
            "userId=\(cloudSession.userID)",
            "yetAnotherServiceToken=\(cloudSession.serviceToken)",
            "serviceToken=\(cloudSession.serviceToken)",
            "locale=en_GB",
            "channel=MI_APP_STORE",
        ].joined(separator: "; ")
    }

    /// 生成与米家 Android 客户端格式兼容的 User-Agent。
    private static func makeUserAgent() -> String {
        let suffix = String((0..<13).map { _ in "ABCDE".randomElement()! })
        return "Android-7.1.1-1.0.0-ONEPLUS A3010-136-\(suffix) APP/xiaomi.smarthome APPV/62830"
    }
}
