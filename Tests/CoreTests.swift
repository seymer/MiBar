import AppKit
import Carbon.HIToolbox
import Darwin
import Foundation

/// 模拟长轮询立即 URL 超时，用于验证二维码轮询不会在超时后继续重试。
final class QRTimeoutURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    private static var count = 0

    static func reset() {
        lock.lock()
        count = 0
        lock.unlock()
    }

    static var requestCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock()
        Self.count += 1
        Self.lock.unlock()
        client?.urlProtocol(self, didFailWithError: URLError(.timedOut))
    }

    override func stopLoading() {}
}

/// 纯逻辑核心测试（不依赖 SwiftUI / Observation 宏，可在命令行直接编译运行）。
@main
struct CoreTests {
    static func main() async {
        var failures = 0
        var passed = 0

        func check(_ condition: @autoclosure () -> Bool, _ name: String) {
            if condition() {
                passed += 1
                print("PASS  \(name)")
            } else {
                failures += 1
                print("FAIL  \(name)")
            }
        }

        /// 清空测试用 UserDefaults suite 并删除残留的空 plist（removePersistentDomain 不会删除文件本身）。
        func cleanupTestSuite(_ suiteName: String, defaults: UserDefaults? = nil) {
            let suiteDefaults = defaults ?? UserDefaults(suiteName: suiteName)
            suiteDefaults?.removePersistentDomain(forName: suiteName)
            suiteDefaults?.synchronize()
            let plistURL = URL(fileURLWithPath: NSHomeDirectory())
                .appendingPathComponent("Library/Preferences/\(suiteName).plist")
            try? FileManager.default.removeItem(at: plistURL)
        }

        // MARK: Data / String 扩展
        check(Data(hexString: "001122aAbB")?.hexString == "001122aabb", "Data hex roundtrip")
        check(Data(hexString: "abc") == nil, "Data rejects odd hex length")
        check(Data(hexString: "zz") == nil, "Data rejects non-hex")
        check("192.168.1.10".isValidIPv4Address, "IPv4 valid")
        check(!"192.168.1.999".isValidIPv4Address, "IPv4 invalid")

        // MARK: JSONValue
        let boolValue = try? JSONDecoder().decode(JSONValue.self, from: Data("true".utf8))
        let intValue = try? JSONDecoder().decode(JSONValue.self, from: Data("42".utf8))
        let doubleValue = try? JSONDecoder().decode(JSONValue.self, from: Data("3.5".utf8))
        let stringValue = try? JSONDecoder().decode(JSONValue.self, from: Data("\"ok\"".utf8))
        check(boolValue?.boolValue == true, "JSONValue bool decode")
        check(intValue?.intValue == 42, "JSONValue int decode")
        check(doubleValue?.intValue == 3, "JSONValue double intValue")
        check(stringValue == .string("ok"), "JSONValue string decode")
        check(doubleValue?.doubleValue == 3.5, "JSONValue double value")
        check(intValue?.doubleValue == 42, "JSONValue int doubleValue")
        check(boolValue?.looseBoolValue == true, "JSONValue loose bool from bool")
        let intZeroValue = try? JSONDecoder().decode(JSONValue.self, from: Data("0".utf8))
        let intOneValue = try? JSONDecoder().decode(JSONValue.self, from: Data("1".utf8))
        check(intZeroValue?.looseBoolValue == false, "JSONValue loose bool from int 0")
        check(intOneValue?.looseBoolValue == true, "JSONValue loose bool from int 1")
        check(stringValue?.looseBoolValue == nil, "JSONValue loose bool nil for string")

        // MARK: 请求编码
        do {
            let request = MiIORequest(id: 7, method: "action", params: [
                MiIOActionParameter(did: "toggle", siid: 2, aiid: 1, input: []),
            ])
            let data = try JSONEncoder().encode(request)
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            let params = json?["params"] as? [[String: Any]]
            check(json?["method"] as? String == "action", "action request method")
            check(params?.first?["aiid"] as? Int == 1, "action request aiid")
            check(params?.first?["siid"] as? Int == 2, "action request siid")
            check(params?.first?["in"] is [Any], "action request in array")
            check(params?.first?["piid"] == nil, "action request has no piid")
        } catch {
            check(false, "action request encoding threw \(error)")
        }
        do {
            let request = MiIORequest(id: 8, method: "set_properties", params: [
                MiIOPropertyParameter(did: "set-on-gradient", siid: 2, piid: 13, value: .double(2.5)),
            ])
            let data = try JSONEncoder().encode(request)
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            let params = json?["params"] as? [[String: Any]]
            check(params?.first?["value"] as? Double == 2.5, "property request double value encoding")
        } catch {
            check(false, "property request encoding threw \(error)")
        }

        // MARK: 加密与报文
        let token = Data(hexString: "00112233445566778899aabbccddeeff")!
        do {
            let plaintext = Data("{\"id\":1,\"method\":\"get_properties\",\"params\":[]}".utf8)
            let encrypted = try MiIOCrypto.encrypt(plaintext, token: token)
            let decrypted = try MiIOCrypto.decrypt(encrypted, token: token)
            check(decrypted == plaintext, "AES encrypt/decrypt roundtrip")
            check(encrypted != plaintext, "AES produces ciphertext")
        } catch {
            check(false, "AES encrypt/decrypt threw \(error)")
        }
        do {
            _ = try MiIOCrypto.encrypt(Data("x".utf8), token: Data([1, 2, 3]))
            check(false, "invalid token should throw")
        } catch {
            check(true, "invalid token throws")
        }

        check(MiIOPacket.hello.count == 32, "hello packet is 32 bytes")

        var handshakeData = Data()
        handshakeData.appendBigEndian(UInt16(0x2131))
        handshakeData.appendBigEndian(UInt16(32))
        handshakeData.appendBigEndian(UInt32(0))
        handshakeData.appendBigEndian(UInt32(0x1122_3344))
        handshakeData.appendBigEndian(UInt32(0x0102_0304))
        handshakeData.append(Data(repeating: 0, count: 16))
        check(handshakeData.count == 32, "handshake test packet length")
        if let handshake = try? MiIOPacket.parseHandshake(handshakeData) {
            check(handshake.deviceID == 0x1122_3344, "handshake deviceID")
            check(handshake.timestamp == 0x0102_0304, "handshake timestamp")
        } else {
            check(false, "handshake parse failed")
        }

        do {
            let payload = Data("{\"id\":1,\"result\":[{\"siid\":2,\"piid\":1,\"code\":0,\"value\":true}]}".utf8)
            let packet = try MiIOPacket.buildCommand(
                payload: payload,
                token: token,
                deviceID: 0x1122_3344,
                timestamp: 0x0102_0304
            )
            check(packet.readUInt16(at: 0) == 0x2131, "packet magic")
            check(Int(packet.readUInt16(at: 2) ?? 0) == packet.count, "packet declared length")
            let response = try MiIOPacket.parseResponse(packet, token: token)
            check(response.result?.first?.siid == 2, "packet roundtrip siid")
            check(response.result?.first?.piid == 1, "packet roundtrip piid")
            check(response.result?.first?.value?.boolValue == true, "packet roundtrip value")
        } catch {
            check(false, "packet roundtrip threw \(error)")
        }

        // MARK: 型号能力
        let lamp38 = LightHardwareModel.profile(for: "xiaomi.light.lamp38")
        check(lamp38.colorTemperatureRange == 2_700...5_100, "lamp38 color temp range")
        check(lamp38.modes.count == 7, "lamp38 mode count")
        check(lamp38.modes.first?.title == "自由调节", "lamp38 first mode")
        check(lamp38.freeModeValue == 0, "lamp38 free mode")
        check(lamp38.modeSiid == 2 && lamp38.modePiid == 15, "lamp38 mode property")
        check(lamp38.delay?.enableSiid == 4 && lamp38.delay?.enablePiid == 1, "lamp38 delay enable property")
        check(lamp38.delay?.timeSiid == 4 && lamp38.delay?.timePiid == 2, "lamp38 delay time property")
        check(lamp38.delay?.remainSiid == 4 && lamp38.delay?.remainPiid == 3, "lamp38 delay remain property")
        check(lamp38.gradientTime?.onPiid == 13 && lamp38.gradientTime?.offPiid == 14, "lamp38 gradient time capability")
        check(lamp38.powerOnState?.options.count == 3, "lamp38 power on state options")
        check(lamp38.focusMode?.siid == 5 && lamp38.focusMode?.recycleNumberPiid == 4, "lamp38 focus mode capability")
        check(lamp38.actions.contains(where: { $0.id == "toggle" && $0.aiid == 1 }), "lamp38 toggle action")
        check(lamp38.vendor == nil, "lamp38 has no vendor capability")

        let lamp22 = LightHardwareModel.profile(for: "yeelink.light.lamp22")
        check(lamp22.colorTemperatureRange == 2_700...6_500, "lamp22 color temp range")
        check(lamp22.modes.count == 5 && lamp22.modes.first?.id == 5 && lamp22.modes.last?.id == 9, "lamp22 modes")
        check(lamp22.freeModeValue == nil, "lamp22 has no free mode value")
        check(lamp22.modeSiid == 2 && lamp22.modePiid == 5, "lamp22 mode property")
        check(lamp22.delay?.enableSiid == 3 && lamp22.delay?.enablePiid == 4, "lamp22 delay enable property")
        check(lamp22.delay?.timeSiid == 3 && lamp22.delay?.timePiid == 2, "lamp22 delay time property")
        check(lamp22.delay?.remainSiid == nil, "lamp22 has no delay remain property")
        check(lamp22.vendor?.customModes.count == 4, "lamp22 custom modes")
        check(lamp22.vendor?.customModes.first?.brightnessPiid == 19, "lamp22 custom mode 1 brightness")
        check(lamp22.vendor?.customModes.last?.temperaturePiid == 26, "lamp22 custom mode 4 temperature")
        check(lamp22.vendor?.pomodoro?.workPiid == 16 && lamp22.vendor?.pomodoro?.breakPiid == 17, "lamp22 pomodoro")
        check(lamp22.vendor?.doubleClick?.modePiid == 7, "lamp22 double click")
        check(lamp22.vendor?.saveStatePiid == 1, "lamp22 save state")
        check(lamp22.gradientTime == nil && lamp22.focusMode == nil, "lamp22 has no lamp38-only capabilities")

        let lamp1 = LightHardwareModel.profile(for: "yeelink.light.lamp1")
        check(lamp1.colorTemperatureRange == 2_700...6_500, "lamp1 color temp range")
        check(lamp1.usesLegacyProtocol && lamp1.legacy?.supportsDelayOff == true, "lamp1 uses legacy protocol with delay off")
        check(lamp1.delay == nil && lamp1.supportsDelayOff, "lamp1 delay off via legacy protocol")
        check(!lamp1.supportsModes && lamp1.modes.isEmpty && lamp1.modePiid == nil, "lamp1 exposes no MIoT modes")
        let lamp1Scenes = lamp1.sceneOptions
        check(lamp1Scenes.count == 6 && lamp1Scenes.allSatisfy(\.isPresetScene), "lamp1 exposes preset scenes")
        check(
            lamp1Scenes.allSatisfy { scene in
                guard let brightness = scene.presetBrightness, let temperature = scene.presetColorTemperature else { return false }
                return (1...100).contains(brightness) && lamp1.colorTemperatureRange.contains(temperature)
            },
            "lamp1 preset scenes stay within brightness and color temperature range"
        )
        check(
            Set(lamp1Scenes.map(\.id)).count == 6 && lamp1Scenes.allSatisfy { $0.id < 0 },
            "lamp1 preset scene ids are unique and negative"
        )
        check(
            lamp1.presetSceneID(brightness: 90, colorTemperature: 4_200) == lamp1Scenes.first?.id,
            "lamp1 preset scene matches by brightness and color temperature"
        )
        check(
            lamp1.presetSceneID(brightness: 33, colorTemperature: 4_000) == nil,
            "lamp1 preset scene ignores non-matching values"
        )
        check(lamp38.presetScenes.isEmpty, "official mode lamps have no preset scenes")
        check(
            lamp38.sceneOptions.map(\.id) == lamp38.modes.map(\.id) && lamp38.sceneOptions.allSatisfy { !$0.isPresetScene },
            "official modes take precedence over preset scenes"
        )
        check(
            LightProfile.makePresetScenes(for: 2_700...5_100).allSatisfy { ($0.presetColorTemperature ?? 0) <= 5_100 },
            "preset scenes clamp to narrower color temperature range"
        )
        if let data = try? JSONEncoder().encode(lamp1Scenes[0]),
           let decoded = try? JSONDecoder().decode(LightModeOption.self, from: data) {
            check(decoded == lamp1Scenes[0], "preset scene Codable roundtrip")
        } else {
            check(false, "preset scene Codable roundtrip threw")
        }
        if let legacyData = "{\"id\":1,\"title\":\"阅读\"}".data(using: .utf8),
           let decoded = try? JSONDecoder().decode(LightModeOption.self, from: legacyData) {
            check(decoded.id == 1 && decoded.presetBrightness == nil && !decoded.isPresetScene, "mode option decodes without preset fields")
        } else {
            check(false, "mode option decode without preset fields failed")
        }
        check(!lamp1.supportsModelSpecificSettings, "lamp1 has no model specific settings")
        check(LightHardwareModel.supportedIdentifiers.contains("yeelink.light.lamp1"), "lamp1 supported identifier")
        check(LightHardwareModel.isBuiltInModel("yeelink.light.lamp1"), "lamp1 built-in model")
        check(LightHardwareModel.displayName(for: "yeelink.light.lamp1") == "米家台灯", "lamp1 display name")
        check(!lamp38.usesLegacyProtocol && !lamp22.usesLegacyProtocol, "MIoT profiles keep MIoT protocol")
        if let data = try? JSONEncoder().encode(lamp1),
           let decoded = try? JSONDecoder().decode(LightProfile.self, from: data) {
            check(decoded == lamp1, "lamp1 profile Codable roundtrip")
        } else {
            check(false, "lamp1 profile Codable roundtrip threw")
        }

        // MARK: 旧版 Yeelight 协议解析
        let legacyState = MiIOLegacyProtocol.parseState(
            [.string("on"), .string("20"), .string("4000"), .string("15")],
            profile: lamp1
        )
        check(legacyState?.isOn == true, "legacy state power on")
        check(legacyState?.brightness == 20, "legacy state brightness")
        check(legacyState?.colorTemperature == 4_000, "legacy state color temperature")
        check(
            legacyState?.delayEnabled == true && legacyState?.delayRemainMinutes == 15 && legacyState?.delayMinutes == 15,
            "legacy state delay off"
        )
        let legacyClamped = MiIOLegacyProtocol.parseState(
            [.string("off"), .int(120), .string("9000"), .string("0")],
            profile: lamp1
        )
        check(legacyClamped?.isOn == false && legacyClamped?.brightness == 100 && legacyClamped?.colorTemperature == 6_500, "legacy state clamps values")
        check(legacyClamped?.delayEnabled == false && legacyClamped?.delayRemainMinutes == 0, "legacy state delay off disabled")
        check(MiIOLegacyProtocol.parseState([.string("on"), .string("20")], profile: lamp1) == nil, "legacy state rejects incomplete response")
        check(
            MiIOLegacyProtocol.parseState([.string("maybe"), .string("20"), .string("4000")], profile: lamp1) == nil,
            "legacy state rejects invalid power"
        )
        check(
            MiIOLegacyProtocol.parseState([.string("on"), .string("0"), .string("4000")], profile: lamp1)?.brightness == 1,
            "legacy state clamps zero brightness"
        )
        check(
            MiIOLegacyProtocol.parseState([.string("on"), .string("30"), .string("4000")], profile: lamp1)?.delayEnabled == false,
            "legacy state without delay value stays off"
        )
        let legacyDelay = MiIOLegacyProtocol.parseDelayState([.string("25")])
        check(legacyDelay.enabled && legacyDelay.minutes == 25 && legacyDelay.remain == 25, "legacy delay state remaining")
        let legacyDelayOff = MiIOLegacyProtocol.parseDelayState([.string("0")])
        check(!legacyDelayOff.enabled && legacyDelayOff.remain == 0, "legacy delay state off")
        check(MiIOLegacyProtocol.parseDelayState([.string("")]).enabled == false, "legacy delay state empty string")
        check(MiIOLegacyProtocol.parseDelayState([.string("99")]).remain == 60, "legacy delay state clamps to 60")
        check(MiIOLegacyProtocol.isOK([.string("ok")]), "legacy reply ok accepted")
        check(!MiIOLegacyProtocol.isOK([.string("error")]), "legacy reply error rejected")
        check(!MiIOLegacyProtocol.isOK(nil), "legacy reply nil rejected")
        check(
            MiIODiagnosticDetail.describe([.string("power"), .string("bright")]) == "\"power\" \"bright\"",
            "legacy diagnostic detail"
        )

        // MARK: 旧版 Yeelight 请求与响应
        do {
            let request = MiIORequest(id: 9, method: "set_power", params: [JSONValue.string("on"), .string("sudden"), .int(0)])
            let data = try JSONEncoder().encode(request)
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            let params = json?["params"] as? [Any]
            check(json?["method"] as? String == "set_power", "legacy request method")
            check(params?.count == 3, "legacy request param count")
            check(params?.first as? String == "on", "legacy request string param")
            check(params?.last as? Int == 0, "legacy request int param")
        } catch {
            check(false, "legacy request encoding threw \(error)")
        }
        do {
            let request = MiIORequest(
                id: 10,
                method: "get_prop",
                params: [JSONValue.string("power"), .string("bright"), .string("ct"), .string("delayoff")]
            )
            let data = try JSONEncoder().encode(request)
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            check(
                (json?["params"] as? [String]) == ["power", "bright", "ct", "delayoff"],
                "legacy get_prop encoding"
            )
        } catch {
            check(false, "legacy get_prop encoding threw \(error)")
        }
        do {
            let response = try JSONDecoder().decode(
                MiIOResponse.self,
                from: Data("{\"id\":1,\"result\":[\"on\",\"20\",\"4000\",\"15\"]}".utf8)
            )
            check(response.legacyResult?.count == 4, "legacy response decodes string array")
            check(response.legacyResult?.first == .string("on"), "legacy response first value")
            check(response.result == nil && response.cronResult == nil, "legacy response has no MIoT or cron results")
        } catch {
            check(false, "legacy response decode threw \(error)")
        }
        do {
            let response = try JSONDecoder().decode(MiIOResponse.self, from: Data("{\"id\":1,\"result\":[\"ok\"]}".utf8))
            check(response.legacyResult == [.string("ok")], "legacy ok response decodes")
        } catch {
            check(false, "legacy ok response decode threw \(error)")
        }
        do {
            let response = try JSONDecoder().decode(
                MiIOResponse.self,
                from: Data("{\"id\":1,\"result\":[{\"type\":0,\"delay\":15,\"mix\":0}]}".utf8)
            )
            check(response.cronResult?.first?.type == 0 && response.cronResult?.first?.delay == 15, "legacy cron response decodes")
            check(response.result == nil && response.legacyResult == nil, "legacy cron response not treated as MIoT")
        } catch {
            check(false, "legacy cron response decode threw \(error)")
        }
        do {
            let response = try JSONDecoder().decode(
                MiIOResponse.self,
                from: Data("{\"id\":1,\"result\":[{\"siid\":2,\"piid\":1,\"code\":0,\"value\":true}]}".utf8)
            )
            check(
                response.result?.first?.siid == 2 && response.legacyResult == nil && response.cronResult == nil,
                "MIoT response still decodes after legacy support"
            )
        } catch {
            check(false, "MIoT response decode threw \(error)")
        }

        // MARK: 旧版取消幂等与历史写盘代数
        check(
            MiIOClient.isBenignLegacyCancelRejection(MiIOClientError.commandRejected("cron_del")),
            "legacy cron_del rejection treated as idempotent success"
        )
        check(
            !MiIOClient.isBenignLegacyCancelRejection(DatagramTransportError.timeout),
            "legacy cron_del transport error still fails"
        )
        check(
            !MiIOClient.isBenignLegacyCancelRejection(MiIOClientError.commandFailed(code: -704, message: nil)),
            "legacy cron_del other device error still fails"
        )

        let generationBeforeClear: UInt64 = 3
        let generationAfterClear: UInt64 = 4
        check(
            MiIOClient.shouldWriteHistory(generation: generationBeforeClear, current: generationBeforeClear),
            "history write with current generation allowed"
        )
        check(
            !MiIOClient.shouldWriteHistory(generation: generationBeforeClear, current: generationAfterClear),
            "history write scheduled before clear is suppressed"
        )
        check(
            MiIOClient.shouldWriteHistory(generation: generationAfterClear, current: generationAfterClear),
            "history write scheduled after clear is allowed"
        )
        // 按 MAC 隔离：清除 A（代数 +1）不应影响 B 的旧调度快照。
        var generationsByMAC: [String: UInt64] = ["AABBCCDDEEFF": 3, "112233445566": 7]
        generationsByMAC["AABBCCDDEEFF", default: 0] &+= 1
        check(
            !MiIOClient.shouldWriteHistory(generation: 3, currentByMAC: generationsByMAC, mac: "AABBCCDDEEFF"),
            "clearing MAC A suppresses its stale write"
        )
        check(
            MiIOClient.shouldWriteHistory(generation: 7, currentByMAC: generationsByMAC, mac: "112233445566"),
            "clearing MAC A does not suppress MAC B"
        )
        check(
            MiIOClient.shouldWriteHistory(generation: 4, currentByMAC: generationsByMAC, mac: "AABBCCDDEEFF"),
            "MAC A write after clear is allowed"
        )

        // MARK: MiIO 超时/重试控制流策略
        check(MiIOCommandRetryPolicy.maxAttempts == 2, "miio retry max attempts")
        check(
            MiIOCommandRetryPolicy.failureKind(for: CancellationError()) == .cancelled,
            "miio retry classifies cancellation"
        )
        check(
            MiIOCommandRetryPolicy.failureKind(for: MiIOClientError.commandFailed(code: -704, message: nil)) == .device,
            "miio retry classifies device error"
        )
        check(
            MiIOCommandRetryPolicy.failureKind(for: DatagramTransportError.timeout) == .transport,
            "miio retry classifies transport error"
        )
        var retryAttempts: [Int] = []
        do {
            let value: String = try await MiIOCommandRetryPolicy.run { attempt in
                retryAttempts.append(attempt)
                if attempt == 0 { throw DatagramTransportError.timeout }
                return "ok"
            }
            check(
                value == "ok" && retryAttempts == [0, 1],
                "miio retries once after transport failure"
            )
        } catch {
            check(false, "miio retry transport then success threw \(error)")
        }
        var timeoutAttempts = 0
        do {
            let _: String = try await MiIOCommandRetryPolicy.run { (_: Int) async throws -> String in
                timeoutAttempts += 1
                throw DatagramTransportError.timeout
            }
            check(false, "miio timeout should not succeed")
        } catch let error as DatagramTransportError {
            if case .timeout = error {
                check(timeoutAttempts == 2, "miio retries transport failure twice then throws")
            } else {
                check(false, "miio timeout threw unexpected transport error")
            }
        } catch {
            check(false, "miio timeout threw unexpected \(error)")
        }
        var deviceAttempts = 0
        do {
            let _: String = try await MiIOCommandRetryPolicy.run { (_: Int) async throws -> String in
                deviceAttempts += 1
                throw MiIOClientError.commandFailed(code: -704, message: "rejected")
            }
            check(false, "miio device rejection should not succeed")
        } catch let error as MiIOClientError {
            if case let .commandFailed(code, _) = error, code == -704 {
                check(deviceAttempts == 1, "miio device rejection is not retried")
            } else {
                check(false, "miio device rejection threw unexpected client error")
            }
        } catch {
            check(false, "miio device rejection threw unexpected \(error)")
        }
        var cancelAttempts = 0
        do {
            let _: String = try await MiIOCommandRetryPolicy.run { (_: Int) async throws -> String in
                cancelAttempts += 1
                throw CancellationError()
            }
            check(false, "miio cancellation should not succeed")
        } catch is CancellationError {
            check(cancelAttempts == 1, "miio cancellation is not retried")
        } catch {
            check(false, "miio cancellation threw unexpected \(error)")
        }

        // MARK: 扫码登录轮询状态机策略
        check(XiaomiQRLoginPolicy.decision(forHTTPStatus: 200) == .authorize, "qr status 200 authorizes")
        for expiredStatus in [401, 403, 404] {
            check(
                XiaomiQRLoginPolicy.decision(forHTTPStatus: expiredStatus) == .expired,
                "qr status \(expiredStatus) expires"
            )
        }
        check(
            XiaomiQRLoginPolicy.decision(forHTTPStatus: 429) == .retry(after: 3.0),
            "qr status 429 backs off 3s"
        )
        check(
            XiaomiQRLoginPolicy.decision(forHTTPStatus: 500) == .retry(after: 1.5)
                && XiaomiQRLoginPolicy.decision(forHTTPStatus: 503) == .retry(after: 1.5),
            "qr 5xx backs off 1.5s"
        )
        check(
            XiaomiQRLoginPolicy.decision(forHTTPStatus: 400) == .fail(status: 400)
                && XiaomiQRLoginPolicy.decision(forHTTPStatus: 302) == .fail(status: 302),
            "qr other HTTP status fails"
        )
        check(
            XiaomiQRLoginPolicy.decision(forURLError: .timedOut) == .expired,
            "qr long-poll timeout expires"
        )
        check(
            XiaomiQRLoginPolicy.decision(forURLError: .cancelled) == .cancelled,
            "qr URL cancelled maps to cancelled"
        )
        for retryCode in [URLError.Code.networkConnectionLost, .notConnectedToInternet, .cannotConnectToHost, .dnsLookupFailed] {
            check(
                XiaomiQRLoginPolicy.decision(forURLError: retryCode) == .retry(after: 1.5),
                "qr transient network error \(retryCode.rawValue) retries"
            )
        }
        check(
            XiaomiQRLoginPolicy.decision(forURLError: .badURL) == .propagate,
            "qr unclassified URL error propagates"
        )
        check(
            XiaomiQRLoginPolicy.clampedRetryDelay(3, remaining: 0) == nil
                && XiaomiQRLoginPolicy.clampedRetryDelay(3, remaining: -1) == nil,
            "qr retry delay nil when no time remains"
        )
        check(
            XiaomiQRLoginPolicy.clampedRetryDelay(3, remaining: 5) == 3
                && XiaomiQRLoginPolicy.clampedRetryDelay(3, remaining: 1) == 1,
            "qr retry delay clamps to remaining time"
        )

        // MARK: 扫码长轮询循环回归
        do {
            QRTimeoutURLProtocol.reset()
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [QRTimeoutURLProtocol.self]
            let session = URLSession(configuration: config)
            let client = XiaomiCloudClient(session: session)
            let challenge = XiaomiQRChallenge(
                imageData: Data(),
                loginURL: URL(string: "https://account.xiaomi.com/login")!,
                pollingURL: URL(string: "https://api.io.mi.com/poll")!,
                timeout: 5
            )
            do {
                _ = try await client.waitForAuthorization(challenge)
                check(false, "qr timedOut throws qrExpired")
            } catch let error as XiaomiCloudError {
                if case .qrExpired = error {
                    check(true, "qr timedOut throws qrExpired")
                } else {
                    check(false, "qr timedOut throws qrExpired (got \(error))")
                }
            } catch {
                check(false, "qr timedOut throws qrExpired (unexpected \(error))")
            }
            check(QRTimeoutURLProtocol.requestCount == 1, "qr timedOut exits polling after one request")
            session.invalidateAndCancel()
        }

        // MARK: 型号专属能力归一化
        if let gradient = lamp38.gradientTime {
            check(gradient.normalized(-1) == 0, "gradient clamps lower bound")
            check(gradient.normalized(7) == 5, "gradient clamps upper bound")
            check(gradient.normalized(2.3) == 2.5, "gradient rounds up to 0.5 step")
            check(gradient.normalized(2.2) == 2.0, "gradient rounds down to 0.5 step")
        } else {
            check(false, "lamp38 gradient capability missing")
        }
        if let focus = lamp38.focusMode {
            check(focus.normalizedFocusMinutes(0) == 1 && focus.normalizedFocusMinutes(120) == 90, "focus minutes clamp")
            check(focus.normalizedRestMinutes(0) == 1 && focus.normalizedRestMinutes(120) == 90, "rest minutes clamp")
            check(focus.normalizedRecycleCount(0) == 1 && focus.normalizedRecycleCount(100) == 60, "recycle count clamp")
        } else {
            check(false, "lamp38 focus capability missing")
        }
        if let powerOn = lamp38.powerOnState {
            check(powerOn.isValid(0) && powerOn.isValid(2) && !powerOn.isValid(3), "power on state validation")
        } else {
            check(false, "lamp38 power on capability missing")
        }
        if let vendor = lamp22.vendor {
            if let doubleClick = vendor.doubleClick {
                check(doubleClick.isValidMode(1) && doubleClick.isValidMode(2) && !doubleClick.isValidMode(3), "double click mode validation")
            } else {
                check(false, "lamp22 double click capability missing")
            }
            if let pomodoro = vendor.pomodoro {
                check(pomodoro.normalizedWorkMinutes(0) == 1 && pomodoro.normalizedWorkMinutes(99) == 60, "pomodoro work clamp")
                check(pomodoro.normalizedBreakMinutes(0) == 1 && pomodoro.normalizedBreakMinutes(99) == 60, "pomodoro break clamp")
            } else {
                check(false, "lamp22 pomodoro capability missing")
            }
            if let mode = vendor.customModes.first {
                check(mode.normalizedBrightness(0) == 1 && mode.normalizedBrightness(200) == 100, "custom mode brightness clamp")
                check(mode.normalizedTemperature(1_000) == 2_700 && mode.normalizedTemperature(9_000) == 6_500, "custom mode temperature clamp")
            } else {
                check(false, "lamp22 custom mode capability missing")
            }
        } else {
            check(false, "lamp22 vendor capability missing")
        }
        check(lamp38.supportsModelSpecificSettings && lamp22.supportsModelSpecificSettings, "profiles support model specific settings")

        let unknown = LightHardwareModel.profile(for: "some.unknown.light")
        check(unknown.colorTemperatureRange == 2_700...6_500, "unknown profile default range")
        check(unknown.modes.isEmpty && unknown.delay == nil && !unknown.supportsModes, "unknown profile has no modes/delay")
        check(!unknown.supportsModelSpecificSettings, "unknown profile has no model specific settings")
        check(LightHardwareModel.displayName(for: "XIAOMI.LIGHT.LAMP38") == "米家台灯2 清视版", "model display name normalizes case")
        check(LightHardwareModel.supportedIdentifiers.contains("xiaomi.light.lamp38"), "supported identifiers contains lamp38")

        // MARK: MIoT 规格解析与动态 profile
        check(
            MiIOSpecParser.urnName(from: "urn:miot-spec-v2:service:light:00007802:xiaomi-lamp38:1:0000C802") == "light",
            "spec URN service name"
        )
        check(MiIOSpecParser.urnName(from: "invalid-urn") == nil, "spec URN invalid returns nil")

        let instancesJSON = """
        {
          "instances": [
            {"model": "Example.Light.Lamp99", "version": 1, "type": "urn:miot-spec-v2:device:light:0000A001:example-lamp99:1:0000C802", "ts": 1788921748},
            {"model": "xiaomi.light.lamp38", "version": 1, "type": "urn:miot-spec-v2:device:light:0000A001:xiaomi-lamp38:1:0000C802"},
            {"model": "broken.entry"}
          ]
        }
        """
        if let instanceMap = try? MiIOSpecParser.parseInstances(from: Data(instancesJSON.utf8)) {
            check(instanceMap["example.light.lamp99"] == "urn:miot-spec-v2:device:light:0000A001:example-lamp99:1:0000C802", "spec instances envelope map normalizes model")
            check(instanceMap["xiaomi.light.lamp38"] != nil, "spec instances envelope contains built-in model")
            check(instanceMap.count == 2, "spec instances skips malformed entries")
        } else {
            check(false, "spec instances envelope parsing threw")
        }
        let legacyInstancesJSON = """
        [{"type": "urn:test:type", "model": "Example.Light.Legacy"}]
        """
        if let legacyMap = try? MiIOSpecParser.parseInstances(from: Data(legacyInstancesJSON.utf8)) {
            check(legacyMap["example.light.legacy"] == "urn:test:type", "spec instances supports bare array")
        } else {
            check(false, "spec instances bare array parsing threw")
        }
        do {
            _ = try MiIOSpecParser.parseInstances(from: Data("{\"unexpected\":1}".utf8))
            check(false, "spec instances rejects unrelated object")
        } catch {
            check(true, "spec instances rejects unrelated object")
        }

        let lampSpecJSON = """
        {
          "type": "urn:miot-spec-v2:device:light:0000A001:example-lamp99:1:0000C802",
          "description": "Light",
          "services": [
            {
              "iid": 1,
              "type": "urn:miot-spec-v2:service:device-information:00007801:example-lamp99:1:0000C802",
              "properties": [
                {"iid": 1, "type": "urn:miot-spec-v2:property:manufacturer:00000001:example-lamp99:1:0000C802", "format": "string"}
              ]
            },
            {
              "iid": 2,
              "type": "urn:miot-spec-v2:service:light:00007802:example-lamp99:1:0000C802",
              "description": "Light",
              "properties": [
                {"iid": 1, "type": "urn:miot-spec-v2:property:on:00000006:example-lamp99:1:0000C802", "format": "bool"},
                {"iid": 2, "type": "urn:miot-spec-v2:property:brightness:0000000D:example-lamp99:1:0000C802", "format": "uint8", "value-range": [1, 100, 1]},
                {"iid": 3, "type": "urn:miot-spec-v2:property:color-temperature:0000000F:example-lamp99:1:0000C802", "format": "uint32", "value-range": [3000, 6000, 1]},
                {"iid": 4, "type": "urn:miot-spec-v2:property:mode:00000008:example-lamp99:1:0000C802", "format": "uint8", "value-list": [
                  {"value": 0, "description": "Auto"},
                  {"value": 1, "description": "Reading", "comment": "阅读"},
                  {"value": 2, "description": "Night"}
                ]},
                {"iid": 5, "type": "urn:miot-spec-v2:property:gradient-time:00000120:example-lamp99:1:0000C802", "format": "float", "value-range": [0, 5, 0.5]},
                {"type": "urn:miot-spec-v2:property:broken:00000000:example-lamp99:1:0000C802"}
              ],
              "actions": [
                {"iid": 1, "type": "urn:miot-spec-v2:action:toggle:00002803:example-lamp99:1:0000C802"},
                {"iid": 2, "type": "urn:miot-spec-v2:action:brightness-up:00002804:example-lamp99:1:0000C802"}
              ]
            },
            {
              "iid": 3,
              "type": "urn:miot-spec-v2:service:delay:00007805:example-lamp99:1:0000C802",
              "properties": [
                {"iid": 1, "type": "urn:miot-spec-v2:property:delay:00000010:example-lamp99:1:0000C802", "format": "bool"},
                {"iid": 2, "type": "urn:miot-spec-v2:property:delay-time:00000011:example-lamp99:1:0000C802", "format": "uint8", "value-range": [1, 60, 1]},
                {"iid": 3, "type": "urn:miot-spec-v2:property:delay-remain-time:00000012:example-lamp99:1:0000C802", "format": "uint8"}
              ]
            }
          ]
        }
        """
        var parsedDynamicProfile: LightProfile?
        if let profile = try? MiIOSpecParser.parseProfile(from: Data(lampSpecJSON.utf8), model: "example.light.lamp99") {
            parsedDynamicProfile = profile
            check(profile.light?.siid == 2 && profile.light?.powerPiid == 1, "spec profile base power property")
            check(profile.brightnessSiid == 2 && profile.brightnessPiid == 2, "spec profile base brightness property")
            check(profile.temperatureSiid == 2 && profile.temperaturePiid == 3, "spec profile base temperature property")
            check(profile.colorTemperatureRange == 3_000...6_000, "spec profile color temperature range")
            check(profile.modes.map(\.id) == [0, 1, 2], "spec profile modes sorted")
            check(profile.modes.first?.title == "Auto", "spec profile mode description fallback")
            check(profile.modes.dropFirst().first?.title == "阅读", "spec profile mode comment preferred")
            check(profile.freeModeValue == 0, "spec profile auto free mode")
            check(profile.supportsModes && profile.modeSiid == 2 && profile.modePiid == 4, "spec profile mode property")
            check(profile.delay?.enableSiid == 3 && profile.delay?.enablePiid == 1, "spec profile delay enable")
            check(profile.delay?.timeSiid == 3 && profile.delay?.timePiid == 2, "spec profile delay time")
            check(profile.delay?.remainSiid == 3 && profile.delay?.remainPiid == 3, "spec profile delay remain")
            check(profile.actions.count == 1 && profile.actions.first?.id == "toggle" && profile.actions.first?.aiid == 1, "spec profile toggle action only")
            check(profile.supportsModelSpecificSettings, "spec profile supports model specific settings with toggle action")
        } else {
            check(false, "spec profile parsing failed")
        }

        let minimalSpecJSON = """
        {
          "services": [
            {
              "iid": 5,
              "type": "urn:miot-spec-v2:service:light:00007802:example-bulb1:1:0000C802",
              "properties": [
                {"iid": 10, "type": "urn:miot-spec-v2:property:on:00000006:example-bulb1:1:0000C802", "format": "bool"},
                {"iid": 11, "type": "urn:miot-spec-v2:property:brightness:0000000D:example-bulb1:1:0000C802", "format": "uint8"},
                {"iid": 12, "type": "urn:miot-spec-v2:property:color-temperature:0000000F:example-bulb1:1:0000C802", "format": "uint32", "value-range": [2700, 6500, 1]}
              ]
            }
          ]
        }
        """
        if let profile = try? MiIOSpecParser.parseProfile(from: Data(minimalSpecJSON.utf8), model: "example.light.bulb1") {
            check(profile.powerSiid == 5 && profile.powerPiid == 10, "minimal spec profile custom power property")
            check(profile.brightnessPiid == 11 && profile.temperaturePiid == 12, "minimal spec profile custom brightness/temperature")
            check(profile.modePiid == nil && profile.modes.isEmpty && !profile.supportsModes, "minimal spec profile has no modes")
            check(profile.delay == nil && !profile.supportsDelayOff, "minimal spec profile has no delay")
            check(profile.freeModeValue == nil, "minimal spec profile has no free mode")
            check(!profile.supportsModelSpecificSettings, "minimal spec profile has no model specific settings")
        } else {
            check(false, "minimal spec profile parsing failed")
        }

        let freeTitleSpecJSON = """
        {
          "services": [
            {
              "iid": 2,
              "type": "urn:miot-spec-v2:service:light:00007802:example-lamp1:1:0000C802",
              "properties": [
                {"iid": 1, "type": "urn:miot-spec-v2:property:on:00000006:example-lamp1:1:0000C802"},
                {"iid": 2, "type": "urn:miot-spec-v2:property:brightness:0000000D:example-lamp1:1:0000C802"},
                {"iid": 3, "type": "urn:miot-spec-v2:property:color-temperature:0000000F:example-lamp1:1:0000C802"},
                {"iid": 4, "type": "urn:miot-spec-v2:property:mode:00000008:example-lamp1:1:0000C802", "value-list": [
                  {"value": 1, "description": "自由调节"},
                  {"value": 2, "description": "阅读"}
                ]}
              ]
            }
          ]
        }
        """
        if let profile = try? MiIOSpecParser.parseProfile(from: Data(freeTitleSpecJSON.utf8), model: "example.light.lamp1") {
            check(profile.freeModeValue == 1, "spec profile recognizes Chinese free mode title")
        } else {
            check(false, "free-title spec profile parsing failed")
        }

        let nonLightSpecJSON = """
        {
          "services": [
            {
              "iid": 2,
              "type": "urn:miot-spec-v2:service:switch:0000780A:example-switch1:1:0000C802",
              "properties": [
                {"iid": 1, "type": "urn:miot-spec-v2:property:on:00000006:example-switch1:1:0000C802", "format": "bool"}
              ]
            }
          ]
        }
        """
        let nonLightProfile = try? MiIOSpecParser.parseProfile(from: Data(nonLightSpecJSON.utf8), model: "example.switch.switch1")
        check(nonLightProfile == nil, "spec profile rejects non-light device")

        // MARK: 规格缓存
        let tempCacheDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mibar-spec-cache-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempCacheDir) }
        let cache = MiIOSpecCache(directory: tempCacheDir)
        check(cache.cachedProfile(for: "example.light.lamp99") == nil, "spec cache starts empty")
        if let dynamicProfile = parsedDynamicProfile {
            cache.saveProfile(dynamicProfile, type: "urn:test:type", for: "Example.Light.Lamp99")
            cache.saveInstances(["Example.Light.Lamp99": "urn:test:type"])
            let reloadedCache = MiIOSpecCache(directory: tempCacheDir)
            check(reloadedCache.cachedProfile(for: "example.light.lamp99") == dynamicProfile, "spec profile cache persists across instances")
            check(reloadedCache.cachedType(for: "example.light.lamp99") == "urn:test:type", "spec instances cache persists across instances")
            check(reloadedCache.cachedProfile(for: "example.light.lamp99", maxAge: -1) == nil, "spec cache maxAge filters expired entries")
            check(reloadedCache.cachedProfileEntry(for: "example.light.lamp99") != nil, "spec cache entry remains for offline fallback")
            let encoded = try? JSONEncoder().encode(dynamicProfile)
            let decoded = encoded.flatMap { try? JSONDecoder().decode(LightProfile.self, from: $0) }
            check(decoded == dynamicProfile, "dynamic profile Codable roundtrip")
        } else {
            check(false, "dynamic profile fixture missing for cache tests")
        }
        if let data = try? JSONEncoder().encode(lamp38),
           let decoded = try? JSONDecoder().decode(LightProfile.self, from: data) {
            check(decoded == lamp38, "lamp38 profile Codable roundtrip")
        } else {
            check(false, "lamp38 profile Codable roundtrip threw")
        }
        if let data = try? JSONEncoder().encode(lamp22),
           let decoded = try? JSONDecoder().decode(LightProfile.self, from: data) {
            check(decoded == lamp22, "lamp22 profile Codable roundtrip")
        } else {
            check(false, "lamp22 profile Codable roundtrip threw")
        }
        check(
            lamp38.powerSiid == 2 && lamp38.powerPiid == 1 && lamp38.brightnessPiid == 2 && lamp38.temperaturePiid == 3,
            "built-in profile base property fallback"
        )
        check(LightHardwareModel.isBuiltInModel("XIAOMI.LIGHT.LAMP38"), "built-in model detection normalizes case")
        check(!LightHardwareModel.isBuiltInModel("example.light.lamp99"), "unknown model not built-in")
        check(LightHardwareModel.displayName(for: "example.light.lamp99") == "米家台灯 lamp99", "unknown model display name")
        check(LightHardwareModel.displayName(for: "") == "米家台灯", "empty model display name")

        let cloudLight = XiaomiCloudDevice(
            did: "1",
            name: "书房灯",
            model: "Example.Light.Lamp99",
            token: String(repeating: "a", count: 32),
            localIP: "192.168.1.5"
        )
        let cloudSensor = XiaomiCloudDevice(
            did: "2",
            name: "温湿度计",
            model: "miaomiaoce.sensor_ht.t2",
            token: String(repeating: "b", count: 32),
            localIP: ""
        )
        check(cloudLight.isLight && !cloudLight.isThermometer, "cloud device light detection")
        check(!cloudSensor.isLight && cloudSensor.isThermometer, "cloud device sensor detection")

        // MARK: 快捷键模型
        check(HotKeyShortcut.default.displayString == "⌥⌘L", "default shortcut display")
        check(
            HotKeyShortcut(keyCode: UInt32(kVK_F6), carbonModifiers: 0).displayString == "F6",
            "function key display"
        )
        check(
            HotKeyShortcut(keyCode: UInt32(kVK_ANSI_A), carbonModifiers: UInt32(cmdKey | shiftKey)).displayString == "⇧⌘A",
            "modifier order display"
        )
        check(HotKeyShortcut.isFunctionKey(UInt32(kVK_F6)), "isFunctionKey true")
        check(!HotKeyShortcut.isFunctionKey(UInt32(kVK_ANSI_L)), "isFunctionKey false")
        if let data = try? JSONEncoder().encode(HotKeyShortcut.default),
           let decoded = try? JSONDecoder().decode(HotKeyShortcut.self, from: data) {
            check(decoded == HotKeyShortcut.default, "shortcut Codable roundtrip")
        } else {
            check(false, "shortcut Codable roundtrip threw")
        }

        // MARK: LightState
        let defaultState = LightState()
        check(defaultState.mode == nil && !defaultState.delayEnabled && defaultState.delayRemainMinutes == 0, "LightState defaults")
        check(
            defaultState.onGradientTime == nil
                && defaultState.offGradientTime == nil
                && defaultState.powerOnState == nil
                && defaultState.focusModeEnabled == nil
                && defaultState.saveStateEnabled == nil
                && defaultState.doubleClickMode == nil
                && defaultState.pomodoroEnabled == nil
                && defaultState.customModes == nil,
            "LightState capability defaults nil"
        )

        var richState = LightState()
        richState.mode = 1
        richState.onGradientTime = 2.5
        richState.offGradientTime = 1.0
        richState.powerOnState = 1
        richState.focusModeEnabled = true
        richState.focusMinutes = 30
        richState.restMinutes = 10
        richState.focusRecycleCount = 3
        richState.saveStateEnabled = true
        richState.doubleClickEnabled = true
        richState.doubleClickMode = 2
        richState.pomodoroEnabled = false
        richState.pomodoroWorkMinutes = 25
        richState.pomodoroBreakMinutes = 5
        richState.customModes = [LightCustomModeState(id: 1, brightness: 80, temperature: 4_000)]

        var freshState = LightState(isOn: true, brightness: 70, colorTemperature: 3_500)
        freshState.preserveMissingCapabilities(from: richState)
        check(freshState.mode == 1 && freshState.onGradientTime == 2.5 && freshState.offGradientTime == 1.0, "preserve gradient and mode")
        check(freshState.powerOnState == 1 && freshState.focusModeEnabled == true, "preserve power on and focus flag")
        check(freshState.focusMinutes == 30 && freshState.restMinutes == 10 && freshState.focusRecycleCount == 3, "preserve focus settings")
        check(freshState.saveStateEnabled == true && freshState.doubleClickMode == 2, "preserve lamp22 vendor flags")
        check(freshState.pomodoroWorkMinutes == 25 && freshState.pomodoroBreakMinutes == 5, "preserve pomodoro settings")
        check(freshState.customModes?.first?.brightness == 80 && freshState.customModes?.first?.temperature == 4_000, "preserve custom modes")
        check(freshState.isOn && freshState.brightness == 70, "preserve keeps fresh base state")

        var overrideFresh = freshState
        overrideFresh.onGradientTime = 4.0
        overrideFresh.preserveMissingCapabilities(from: richState)
        check(overrideFresh.onGradientTime == 4.0, "preserve does not overwrite fresh values")

        // MARK: 菜单栏偏好与摘要格式
        let defaultPrefs = MenuBarPreferences()
        check(
            defaultPrefs.iconStyle == .bulb
                && defaultPrefs.activeColor == .warm
                && defaultPrefs.thermometerFormat == .both
                && !defaultPrefs.showDelayCountdown
                && defaultPrefs.clickToTogglePower,
            "menu bar preferences defaults"
        )
        if let data = try? JSONEncoder().encode(MenuBarPreferences(
            iconStyle: .deskLamp,
            activeColor: .blue,
            thermometerFormat: .temperature,
            showDelayCountdown: true,
            clickToTogglePower: false
        )), let decoded = try? JSONDecoder().decode(MenuBarPreferences.self, from: data) {
            check(
                decoded.iconStyle == .deskLamp
                    && decoded.activeColor == .blue
                    && decoded.thermometerFormat == .temperature
                    && decoded.showDelayCountdown
                    && !decoded.clickToTogglePower,
                "menu bar preferences roundtrip"
            )
        } else {
            check(false, "menu bar preferences roundtrip threw")
        }
        do {
            let decoded = try JSONDecoder().decode(MenuBarPreferences.self, from: Data("{}".utf8))
            check(decoded == MenuBarPreferences(), "menu bar preferences missing fields default")
        } catch {
            check(false, "menu bar preferences missing fields decode threw")
        }
        do {
            let decoded = try JSONDecoder().decode(
                MenuBarPreferences.self,
                from: Data("{\"iconStyle\":\"circleBulb\",\"showDelayCountdown\":true}".utf8)
            )
            check(
                decoded.iconStyle == .circleBulb
                    && decoded.showDelayCountdown
                    && decoded.activeColor == .warm
                    && decoded.clickToTogglePower,
                "menu bar preferences partial decode"
            )
        } catch {
            check(false, "menu bar preferences partial decode threw")
        }
        // 旧版本保存的 bar / dot 样式已移除，解码时回退为默认灯泡而不是让整份偏好失败。
        for legacy in ["bar", "dot", "unknown"] {
            do {
                let decoded = try JSONDecoder().decode(
                    MenuBarPreferences.self,
                    from: Data("{\"iconStyle\":\"\(legacy)\",\"clickToTogglePower\":false}".utf8)
                )
                check(
                    decoded.iconStyle == .bulb && !decoded.clickToTogglePower,
                    "menu bar legacy icon style \(legacy) falls back to bulb"
                )
            } catch {
                check(false, "menu bar legacy icon style \(legacy) decode threw")
            }
        }
        check(MenuBarIconStyle.allCases.count == 5, "menu bar icon style count")
        check(
            MenuBarIconStyle.bulb.offSymbolName == "lightbulb" && MenuBarIconStyle.bulb.onSymbolName == "lightbulb.fill"
                && MenuBarIconStyle.circleBulb.offSymbolName == "lightbulb.circle" && MenuBarIconStyle.circleBulb.onSymbolName == "lightbulb.circle.fill"
                && MenuBarIconStyle.led.offSymbolName == "lightbulb.led" && MenuBarIconStyle.led.onSymbolName == "lightbulb.led.fill"
                && MenuBarIconStyle.deskLamp.offSymbolName == "lamp.desk" && MenuBarIconStyle.deskLamp.onSymbolName == "lamp.desk.fill"
                && MenuBarIconStyle.tableLamp.offSymbolName == "lamp.table" && MenuBarIconStyle.tableLamp.onSymbolName == "lamp.table.fill",
            "menu bar icon SF Symbols and fill variants"
        )
        check(
            MenuBarIconStyle.allCases.allSatisfy { $0.onSymbolName == $0.offSymbolName + ".fill" },
            "menu bar icon on state uses fill variant"
        )
        check(
            MenuBarIconStyle.circleBulb.symbolPointSize == 19
                && MenuBarIconStyle.bulb.symbolPointSize == 13
                && MenuBarIconStyle.led.symbolPointSize == 13
                && MenuBarIconStyle.deskLamp.symbolPointSize == 13
                && MenuBarIconStyle.tableLamp.symbolPointSize == 13,
            "menu bar circle icon enlarged to match visual size"
        )
        check(MenuBarActiveColor.allCases.count == 7 && ThermometerMenuBarFormat.allCases.count == 3, "menu bar option counts")
        check(ThermometerConfiguration().showInMenuBar == false, "thermometer menu bar summary defaults off")
        check(
            ThermometerConfiguration(devices: [], showInMenuBar: true).showInMenuBar,
            "thermometer menu bar summary can be enabled"
        )

        let bothReading = ThermometerReading(temperature: 24.5, humidity: 55, battery: 80)
        check(bothReading.menuBarSummary(format: .both) == "24.5°C 55%", "menu bar summary both")
        check(bothReading.menuBarSummary(format: .temperature) == "24.5°C", "menu bar summary temperature")
        check(bothReading.menuBarSummary(format: .humidity) == "55%", "menu bar summary humidity")
        let tempOnlyReading = ThermometerReading(temperature: 20.0)
        check(tempOnlyReading.menuBarSummary(format: .humidity).isEmpty, "menu bar summary missing humidity empty")
        let humidityOnlyReading = ThermometerReading(humidity: 40)
        check(humidityOnlyReading.menuBarSummary(format: .temperature).isEmpty, "menu bar summary missing temperature empty")

        // MARK: 延时关灯提醒策略
        check(DelayOffReminderPolicy.reminderDelay(forRemainingMinutes: 0) == nil, "reminder delay 0 nil")
        check(DelayOffReminderPolicy.reminderDelay(forRemainingMinutes: 1) == nil, "reminder delay 1 nil")
        check(DelayOffReminderPolicy.reminderDelay(forRemainingMinutes: 2) == 60, "reminder delay 2 min")
        check(DelayOffReminderPolicy.reminderDelay(forRemainingMinutes: 15) == 840, "reminder delay 15 min")
        check(DelayOffReminderPolicy.reminderDelay(forRemainingMinutes: 60) == 3540, "reminder delay 60 min")
        check(DelayOffReminderPolicy.reminderContent(forRemainingMinutes: 1) == nil, "reminder content nil for 1 min")
        check(
            DelayOffReminderPolicy.reminderContent(forRemainingMinutes: 30)?.title == "台灯即将自动关闭"
                && DelayOffReminderPolicy.reminderContent(forRemainingMinutes: 30)?.body == "延时关灯将在 1 分钟后结束",
            "reminder content text"
        )
        check(
            DelayOffReminderPolicy.pollDecision(wasEnabled: true, isEnabled: false) == .stopAndRefresh,
            "delay poll finish stops and refreshes"
        )
        check(
            DelayOffReminderPolicy.pollDecision(wasEnabled: false, isEnabled: false) == .stop,
            "delay poll disabled stops without refresh"
        )
        check(
            DelayOffReminderPolicy.pollDecision(wasEnabled: true, isEnabled: true) == .keepPolling,
            "delay poll still enabled keeps polling"
        )
        check(
            DelayOffReminderPolicy.pollDecision(wasEnabled: false, isEnabled: true) == .keepPolling,
            "delay poll externally enabled keeps polling"
        )

        // MARK: 诊断记录
        let readParams = [
            MiIOPropertyParameter(did: "power", siid: 2, piid: 1, value: nil),
            MiIOPropertyParameter(did: "brightness", siid: 2, piid: 2, value: nil),
            MiIOPropertyParameter(did: "delay", siid: 4, piid: 1, value: nil),
        ]
        check(
            MiIODiagnosticDetail.describe(readParams) == "siid2/piid1,2 siid4/piid1",
            "diagnostic detail read params"
        )
        let writeParams = [
            MiIOPropertyParameter(did: "set-mode", siid: 2, piid: 15, value: .int(0)),
            MiIOPropertyParameter(did: "set-brightness", siid: 2, piid: 2, value: .int(50)),
            MiIOPropertyParameter(did: "set-power", siid: 2, piid: 1, value: .bool(true)),
            MiIOPropertyParameter(did: "set-gradient", siid: 2, piid: 13, value: .double(2.5)),
        ]
        check(
            MiIODiagnosticDetail.describe(writeParams) == "siid2/piid15=0,piid2=50,piid1=true,piid13=2.5",
            "diagnostic detail write params"
        )
        let actionParams = [MiIOActionParameter(did: "toggle", siid: 2, aiid: 1, input: [])]
        check(MiIODiagnosticDetail.describe(actionParams) == "siid2/aiid1", "diagnostic detail action")
        check(MiIODiagnosticDetail.describe([MiIOPropertyParameter]()) == "-", "diagnostic detail empty")

        let diagnosticsBuffer = MiIODiagnostics(capacity: 3)
        for index in 1...5 {
            diagnosticsBuffer.record(MiIODiagnosticEntry(
                method: "get_properties",
                detail: "siid2/piid1",
                durationMilliseconds: index,
                outcome: .success
            ))
        }
        let recordedEntries = diagnosticsBuffer.recentEntries()
        check(recordedEntries.count == 3, "diagnostics ring capacity")
        check(recordedEntries.map(\.durationMilliseconds) == [3, 4, 5], "diagnostics keeps newest entries")
        diagnosticsBuffer.clear()
        check(diagnosticsBuffer.recentEntries().isEmpty, "diagnostics clear")

        let successEntry = MiIODiagnosticEntry(method: "get_properties", detail: "siid2/piid1", durationMilliseconds: 12, outcome: .success)
        check(!successEntry.isFailure && successEntry.outcomeText == "成功", "diagnostic success entry")
        let deviceErrorEntry = MiIODiagnosticEntry(
            method: "set_properties",
            detail: "siid2/piid2=50",
            durationMilliseconds: 20,
            outcome: .deviceError(code: -704, message: "rejected")
        )
        check(
            deviceErrorEntry.isFailure
                && deviceErrorEntry.outcomeText.contains("-704")
                && deviceErrorEntry.outcomeText.contains("rejected"),
            "diagnostic device error entry"
        )
        check(
            MiIODiagnosticEntry(method: "get_properties", detail: "-", durationMilliseconds: 0, outcome: .cancelled).outcomeText == "已取消",
            "diagnostic cancelled entry"
        )
        check(
            MiIODiagnosticEntry(method: "get_properties", detail: "-", durationMilliseconds: 0, outcome: .transportError("超时")).outcomeText.contains("超时"),
            "diagnostic transport error entry"
        )
        check(
            MiIODiagnosticEntry(method: "action", detail: "siid2/aiid1", durationMilliseconds: 0, outcome: .clientError("bad")).isFailure,
            "diagnostic client error entry"
        )

        let secretToken = "0123456789abcdef0123456789abcdef"
        let sanitized = MiIODiagnosticReport.sanitize(
            "token=\(secretToken) upper=\(secretToken.uppercased())",
            secrets: [secretToken]
        )
        check(!sanitized.lowercased().contains(secretToken), "diagnostic sanitize removes token")
        check(sanitized.contains("<redacted>"), "diagnostic sanitize marks redacted")
        let genericHex = MiIODiagnosticReport.sanitize("value aabbccddeeff00112233445566778899 end")
        check(!genericHex.contains("aabbccddeeff00112233445566778899"), "diagnostic sanitize generic 32 hex")
        check(MiIODiagnosticReport.sanitize("id 1234abcd") == "id 1234abcd", "diagnostic sanitize keeps short hex")

        let diagnosticReport = MiIODiagnosticReport.makeReport(
            generatedAt: Date(timeIntervalSince1970: 0),
            appVersion: "1.5.0 (2)",
            systemVersion: "macOS 26.0",
            deviceLines: ["型号: xiaomi.light.lamp38", "Token: \(secretToken)"],
            profileLines: ["色温范围: 2700–5100K"],
            entries: [successEntry, deviceErrorEntry],
            secrets: [secretToken]
        )
        check(
            diagnosticReport.contains("MiBar 诊断信息")
                && diagnosticReport.contains("xiaomi.light.lamp38")
                && diagnosticReport.contains("get_properties")
                && diagnosticReport.contains("set_properties")
                && diagnosticReport.contains("2700–5100K"),
            "diagnostic report sections"
        )
        check(!diagnosticReport.contains(secretToken), "diagnostic report redacts token")
        check(diagnosticReport.contains("设备错误 -704"), "diagnostic report includes error code")
        check(diagnosticReport.contains("set_properties siid2/piid2=50"), "diagnostic report includes detail")

        // MARK: 使用统计
        var usageCalendar = Calendar(identifier: .gregorian)
        usageCalendar.timeZone = TimeZone(secondsFromGMT: 0)!
        func usageDate(_ day: Int, _ hour: Int, _ minute: Int, _ second: Int) -> Date {
            usageCalendar.date(from: DateComponents(
                year: 2026, month: 12, day: day, hour: hour, minute: minute, second: second
            ))!
        }

        var usageTracker = LightUsageTracker()
        usageTracker.record(isOn: true, modeTitle: "阅读", at: usageDate(20, 10, 0, 0), calendar: usageCalendar)
        usageTracker.record(isOn: true, modeTitle: "阅读", at: usageDate(20, 10, 0, 5), calendar: usageCalendar)
        usageTracker.record(isOn: true, modeTitle: "阅读", at: usageDate(20, 10, 0, 10), calendar: usageCalendar)
        check(
            usageTracker.day(for: usageDate(20, 10, 0, 10), calendar: usageCalendar)?.onSeconds == 10,
            "usage accumulates on samples"
        )
        check(
            usageTracker.day(for: usageDate(20, 10, 0, 10), calendar: usageCalendar)?.modeSeconds["阅读"] == 10,
            "usage accumulates mode seconds"
        )
        // 间隔正好等于 maxSampleGap 仍计入，超过则忽略
        usageTracker.record(isOn: true, modeTitle: "阅读", at: usageDate(20, 10, 0, 25), calendar: usageCalendar)
        check(
            usageTracker.day(for: usageDate(20, 10, 0, 25), calendar: usageCalendar)?.onSeconds == 25,
            "usage counts max gap"
        )
        usageTracker.record(isOn: true, modeTitle: "阅读", at: usageDate(20, 10, 0, 50), calendar: usageCalendar)
        check(
            usageTracker.day(for: usageDate(20, 10, 0, 50), calendar: usageCalendar)?.onSeconds == 25,
            "usage ignores long gap"
        )

        var offTracker = LightUsageTracker()
        offTracker.record(isOn: true, modeTitle: "办公", at: usageDate(20, 9, 0, 0), calendar: usageCalendar)
        offTracker.record(isOn: false, modeTitle: nil, at: usageDate(20, 9, 0, 5), calendar: usageCalendar)
        offTracker.record(isOn: false, modeTitle: nil, at: usageDate(20, 9, 0, 10), calendar: usageCalendar)
        check(
            offTracker.day(for: usageDate(20, 9, 0, 10), calendar: usageCalendar)?.onSeconds == 5,
            "usage stops accumulating when off"
        )

        var midnightTracker = LightUsageTracker()
        midnightTracker.record(isOn: true, modeTitle: "温馨", at: usageDate(19, 23, 59, 55), calendar: usageCalendar)
        midnightTracker.record(isOn: true, modeTitle: "温馨", at: usageDate(20, 0, 0, 5), calendar: usageCalendar)
        check(
            midnightTracker.day(for: usageDate(19, 23, 59, 55), calendar: usageCalendar)?.onSeconds == 10,
            "usage attributes interval to previous day"
        )
        check(
            midnightTracker.day(for: usageDate(20, 0, 0, 5), calendar: usageCalendar) == nil,
            "usage new day has no seconds yet"
        )
        let recentUsageDays = midnightTracker.recentDays(2, endingAt: usageDate(20, 12, 0, 0), calendar: usageCalendar)
        check(
            recentUsageDays.count == 2
                && recentUsageDays[0].date == "2026-12-20"
                && recentUsageDays[1].date == "2026-12-19",
            "usage recent days order and fill"
        )
        check(recentUsageDays[1].onSeconds == 10, "usage recent days carries recorded day")

        let combinedUsageDays = [
            LightUsageDay(date: "2026-12-19", onSeconds: 100, modeSeconds: ["阅读": 60, "办公": 40]),
            LightUsageDay(date: "2026-12-20", onSeconds: 200, modeSeconds: ["办公": 120, "阅读": 80]),
        ]
        check(LightUsageTracker.totalOnSeconds(in: combinedUsageDays) == 300, "usage total seconds")
        check(LightUsageTracker.favoriteMode(in: combinedUsageDays)?.title == "办公", "usage favorite mode")
        check(LightUsageTracker.favoriteMode(in: combinedUsageDays)?.seconds == 160, "usage favorite mode seconds")
        check(LightUsageTracker.favoriteMode(in: [LightUsageDay(date: "2026-12-20")]) == nil, "usage favorite mode empty")

        var pruneTracker = LightUsageTracker()
        pruneTracker.record(isOn: true, modeTitle: "阅读", at: usageDate(1, 10, 0, 0), calendar: usageCalendar)
        pruneTracker.record(isOn: true, modeTitle: "阅读", at: usageDate(1, 10, 0, 5), calendar: usageCalendar)
        check(
            pruneTracker.day(for: usageDate(1, 10, 0, 5), calendar: usageCalendar)?.onSeconds == 5,
            "usage records old day before prune"
        )
        pruneTracker.record(
            isOn: false,
            modeTitle: nil,
            at: usageDate(1, 10, 0, 5).addingTimeInterval(100 * 86400),
            calendar: usageCalendar
        )
        check(
            pruneTracker.day(for: usageDate(1, 10, 0, 5), calendar: usageCalendar) == nil,
            "usage prunes expired days"
        )

        check(LightUsageFormat.durationText(seconds: 0) == "0 分钟", "duration text zero")
        check(LightUsageFormat.durationText(seconds: 30) == "<1 分钟", "duration text sub-minute")
        check(LightUsageFormat.durationText(seconds: 60) == "1 分钟", "duration text minute")
        check(LightUsageFormat.durationText(seconds: 3600) == "1 小时", "duration text hour")
        check(LightUsageFormat.durationText(seconds: 5400) == "1 小时 30 分钟", "duration text hour minute")

        // MARK: 温湿度历史导出
        let exportBase = Date(timeIntervalSince1970: 1_766_000_000)
        let historyRecords = [
            ThermometerHistoryRecord(
                timestamp: exportBase.addingTimeInterval(120),
                deviceMAC: "AABBCCDDEEFF",
                temperature: 24.5,
                humidity: 55,
                battery: 80
            ),
            ThermometerHistoryRecord(
                timestamp: exportBase,
                deviceMAC: "AABBCCDDEEFF",
                temperature: 23.0,
                humidity: nil,
                battery: nil
            ),
        ]
        let csvText = ThermometerHistoryExporter.csv(
            records: historyRecords,
            deviceName: "书桌, 温湿度",
            deviceMAC: "AABBCCDDEEFF"
        )
        let csvLines = csvText.split(separator: "\n").map(String.init)
        check(csvLines.count == 3, "history csv line count")
        check(
            csvLines[0] == "timestamp,device_name,device_mac,temperature_c,humidity_percent,battery_percent",
            "history csv header"
        )
        check(
            csvLines[1].contains("\"书桌, 温湿度\"") && csvLines[1].hasSuffix(",23.0,,"),
            "history csv escapes name and leaves empty fields"
        )
        check(csvLines[2].contains(",24.5,55,80"), "history csv second row sorted ascending")
        check(ThermometerHistoryExporter.escapeCSVField("a\"b") == "\"a\"\"b\"", "csv escape quotes")
        check(ThermometerHistoryExporter.escapeCSVField("plain") == "plain", "csv plain field")

        if let csvData = try? ThermometerHistoryExporter.data(
            records: historyRecords,
            deviceName: "书桌",
            deviceMAC: "AABBCCDDEEFF",
            format: .csv,
            exportedAt: exportBase
        ) {
            check(csvData.prefix(3) == Data([0xEF, 0xBB, 0xBF]), "history csv data has UTF-8 BOM")
            check(
                String(data: csvData.dropFirst(3), encoding: .utf8)?.hasPrefix("timestamp,") == true,
                "history csv data content"
            )
        } else {
            check(false, "history csv data threw")
        }
        do {
            let jsonData = try ThermometerHistoryExporter.data(
                records: historyRecords,
                deviceName: "书桌",
                deviceMAC: "AABBCCDDEEFF",
                format: .json,
                exportedAt: exportBase
            )
            let jsonObject = try JSONSerialization.jsonObject(with: jsonData) as? [String: Any]
            let deviceObject = jsonObject?["device"] as? [String: Any]
            let jsonRecords = jsonObject?["records"] as? [[String: Any]]
            check(
                deviceObject?["name"] as? String == "书桌" && deviceObject?["mac"] as? String == "AABBCCDDEEFF",
                "history json device"
            )
            check(jsonRecords?.count == 2, "history json record count")
            check(jsonRecords?.first?["temperature"] as? Double == 23.0, "history json sorted and values")
            check(
                jsonRecords?.first?["humidity"] == nil || jsonRecords?.first?["humidity"] is NSNull,
                "history json missing humidity"
            )
            check(jsonObject?["exportedAt"] is String, "history json exportedAt")
        } catch {
            check(false, "history json threw \(error)")
        }

        let localNoon = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: 12))!
        let exportFileName = ThermometerHistoryExporter.fileName(
            deviceName: "书桌/温湿度",
            mac: "AA:BB:CC:DD:EE:FF",
            format: .csv,
            date: localNoon
        )
        check(
            exportFileName == "MiBar-温湿度-书桌-温湿度-AABBCCDDEEFF-2026-12-20.csv",
            "history file name sanitized"
        )
        check(
            ThermometerHistoryExporter.fileName(deviceName: "  ", mac: "", format: .json, date: localNoon)
                == "MiBar-温湿度-2026-12-20.json",
            "history file name empty device"
        )

        // MARK: 小组件共享存储
        do {
            let suiteName = "com.lujinping.MiBar.tests.\(UUID().uuidString)"
            let store = WidgetSharedStore(suiteName: suiteName)
            defer { cleanupTestSuite(suiteName) }

            check(store.loadSnapshot() == nil, "widget store empty snapshot nil")
            check(store.takePendingCommand() == nil, "widget store empty command nil")

            let baseDate = Date(timeIntervalSince1970: 1_800_000_000)
            let snapshot = WidgetSnapshot(
                lampConfigured: true,
                lampName: "米家台灯2 清视版",
                lampIsOn: true,
                brightness: 70,
                colorTemperature: 5_000,
                thermometerConfigured: true,
                thermometerName: "书桌",
                temperature: 23.5,
                humidity: 51,
                battery: 88,
                updatedAt: baseDate
            )
            store.saveSnapshot(snapshot)
            let loaded = store.loadSnapshot()
            check(loaded == snapshot, "widget snapshot roundtrip")
            let sameContentLater = WidgetSnapshot(
                lampConfigured: true,
                lampName: "米家台灯2 清视版",
                lampIsOn: true,
                brightness: 70,
                colorTemperature: 5_000,
                thermometerConfigured: true,
                thermometerName: "书桌",
                temperature: 23.5,
                humidity: 51,
                battery: 88,
                updatedAt: baseDate.addingTimeInterval(60)
            )
            check(snapshot.hasSameContent(as: sameContentLater), "widget snapshot same content ignores timestamp")
            var changed = sameContentLater
            changed.lampIsOn = false
            check(!snapshot.hasSameContent(as: changed), "widget snapshot detects power change")
            changed = sameContentLater
            changed.temperature = 24.0
            check(!snapshot.hasSameContent(as: changed), "widget snapshot detects temperature change")

            if let data = try? JSONEncoder().encode(snapshot),
               let json = String(data: data, encoding: .utf8)?.lowercased() {
                check(!json.contains("token") && !json.contains("bindkey"), "widget snapshot has no secrets")
            } else {
                check(false, "widget snapshot json encode")
            }

            let command = WidgetPendingCommand(action: .togglePower, createdAt: baseDate)
            store.enqueueCommand(command)
            let taken = store.takePendingCommand()
            check(taken == command, "widget command roundtrip")
            check(taken?.action == .togglePower, "widget command action")
            check(store.takePendingCommand() == nil, "widget command consumed once")

            // 重复写入的待办命令只保留并消费一次，避免重复执行开关。
            store.enqueueCommand(command)
            store.enqueueCommand(command)
            check(store.takePendingCommand() == command, "duplicate widget command stored once")
            check(store.takePendingCommand() == nil, "duplicate widget command consumed once")

            // 命令执行前的校验策略：过期与来源不明命令丢弃。
            let policyNow = Date(timeIntervalSince1970: 1_800_000_500)
            let freshCommand = WidgetPendingCommand(
                action: .togglePower,
                createdAt: policyNow.addingTimeInterval(-5),
                sourceBundleID: MiBarWidgetShared.widgetBundleID
            )
            check(
                WidgetCommandPolicy.decision(for: freshCommand, now: policyNow) == .execute,
                "widget fresh trusted command executes"
            )
            let boundaryCommand = WidgetPendingCommand(
                action: .togglePower,
                createdAt: policyNow.addingTimeInterval(-WidgetCommandPolicy.maxCommandAge),
                sourceBundleID: MiBarWidgetShared.widgetBundleID
            )
            check(
                WidgetCommandPolicy.decision(for: boundaryCommand, now: policyNow) == .dropExpired,
                "widget command at max age expires"
            )
            let expiredCommand = WidgetPendingCommand(
                action: .togglePower,
                createdAt: policyNow.addingTimeInterval(-(WidgetCommandPolicy.maxCommandAge + 1)),
                sourceBundleID: MiBarWidgetShared.widgetBundleID
            )
            check(
                WidgetCommandPolicy.decision(for: expiredCommand, now: policyNow) == .dropExpired,
                "widget expired command drops"
            )
            let untrustedCommand = WidgetPendingCommand(
                action: .togglePower,
                createdAt: policyNow.addingTimeInterval(-5),
                sourceBundleID: "com.example.untrusted"
            )
            check(
                WidgetCommandPolicy.decision(for: untrustedCommand, now: policyNow) == .dropUntrustedSource,
                "widget untrusted source drops"
            )
        }

        // MARK: 偏好同步策略
        do {
            check(PreferencesSyncKey.allCases.count == 2, "sync key count")
            check(
                PreferencesSyncPolicy.allowedCloudKeys == [
                    "sync.menuBarPreferences.v1",
                    "sync.hotKeyShortcut.v1",
                ],
                "sync whitelist exact keys"
            )
            check(
                PreferencesSyncPolicy.allowedCloudKeys.allSatisfy {
                    !$0.lowercased().contains("token") && !$0.lowercased().contains("ip")
                },
                "sync whitelist excludes secrets and ip"
            )

            typealias Record = PreferencesSyncRecord<Int>
            let t0 = Date(timeIntervalSince1970: 1_800_000_000)
            let older = Record(value: 1, modifiedAt: t0)
            let newer = Record(value: 2, modifiedAt: t0.addingTimeInterval(10))
            let same = Record(value: 3, modifiedAt: t0.addingTimeInterval(10))

            let none: (record: Record?, source: PreferencesSyncSource) = PreferencesSyncPolicy.resolve(local: nil, remote: nil)
            check(none.record == nil && none.source == .none, "sync resolve none")
            let localOnly = PreferencesSyncPolicy.resolve(local: older, remote: nil)
            check(localOnly.record == older && localOnly.source == .local, "sync resolve local only")
            let remoteOnly = PreferencesSyncPolicy.resolve(local: nil, remote: newer)
            check(remoteOnly.record == newer && remoteOnly.source == .remote, "sync resolve remote only")
            let remoteWins = PreferencesSyncPolicy.resolve(local: older, remote: newer)
            check(remoteWins.record == newer && remoteWins.source == .remote, "sync resolve remote newer wins")
            let localWins = PreferencesSyncPolicy.resolve(local: newer, remote: older)
            check(localWins.record == newer && localWins.source == .local, "sync resolve local newer wins")
            let tie = PreferencesSyncPolicy.resolve(local: newer, remote: same)
            check(tie.record == newer && tie.source == .local, "sync resolve tie keeps local")

            if let encoded = try? JSONEncoder().encode(newer),
               let decoded = try? JSONDecoder().decode(Record.self, from: encoded) {
                check(decoded == newer, "sync record codable roundtrip")
            } else {
                check(false, "sync record codable roundtrip")
            }
        }

        // MARK: 版本比较与更新检查
        do {
            check(AppVersion("1.5.0") == AppVersion("v1.5.0"), "version v prefix")
            check(AppVersion("V2.0") == AppVersion("2.0"), "version V prefix")
            check(AppVersion("1.5.0-beta.1") == AppVersion("1.5.0"), "version ignores prerelease suffix")
            check(AppVersion("1.5.0+build7") == AppVersion("1.5.0"), "version ignores build suffix")
            check(AppVersion("1.5") == AppVersion("1.5.0"), "version zero padded compare")
            check(AppVersion("1.5")! < AppVersion("1.5.1")!, "version patch greater")
            check(AppVersion("1.10.0")! > AppVersion("1.9.9")!, "version numeric not lexical")
            check(AppVersion("2.0")! > AppVersion("1.99.99")!, "version major greater")
            check(AppVersion("1.5.0") == AppVersion("1.5.0"), "version equality")
            check(AppVersion("1.5.0")?.description == "1.5.0", "version description")
            check(AppVersion("") == nil, "version empty invalid")
            check(AppVersion("abc") == nil, "version non-numeric invalid")
            check(AppVersion("1..2") == nil, "version empty component invalid")
            check(AppVersion("-1.0") == nil, "version negative invalid")
            check(AppVersion("1.2.x") == nil, "version letter component invalid")
            check(AppVersion("v") == nil, "version only prefix invalid")
            check(AppVersion(components: []) == nil, "version empty components invalid")
            check(AppVersion(components: [-1]) == nil, "version negative components invalid")

            let releaseJSON = """
            {
              "tag_name": "v1.6.0",
              "name": "MiBar 1.6.0",
              "html_url": "https://github.com/seymer/MiBar/releases/tag/v1.6.0",
              "body": "  - 新功能  \\n- 修复  ",
              "published_at": "2026-12-20T00:00:00Z",
              "prerelease": false,
              "draft": false
            }
            """
            if let release = try? UpdateChecker.parseRelease(data: Data(releaseJSON.utf8)) {
                check(release.tagName == "v1.6.0", "release parse tag")
                check(release.htmlURL.absoluteString.hasSuffix("/v1.6.0"), "release parse html_url")
                check(release.body == "  - 新功能  \n- 修复  ", "release parse body")
                check(release.prerelease == false && release.draft == false, "release parse flags")

                let available = UpdateChecker.evaluate(currentVersion: "1.5.0", release: release)
                if case .updateAvailable(let current, let latest, let url, let notes) = available {
                    check(current == AppVersion("1.5.0"), "update available current")
                    check(latest == AppVersion("1.6.0"), "update available latest")
                    check(url == release.htmlURL, "update available url")
                    check(notes == "- 新功能  \n- 修复", "update available trimmed notes")
                } else {
                    check(false, "update available result")
                }

                let same = UpdateChecker.evaluate(currentVersion: "v1.6.0", release: release)
                if case .upToDate(let current, let latest) = same {
                    check(current == latest, "update up to date")
                } else {
                    check(false, "update up to date result")
                }

                let newerLocal = UpdateChecker.evaluate(currentVersion: "1.7.0", release: release)
                if case .upToDate = newerLocal {
                    check(true, "update local newer is up to date")
                } else {
                    check(false, "update local newer result")
                }
            } else {
                check(false, "release parse")
            }

            if case .invalidVersion = UpdateChecker.evaluate(currentVersion: "bad", release: GitHubRelease(
                tagName: "v1.6.0",
                name: nil,
                htmlURL: URL(string: "https://example.com")!,
                body: nil,
                publishedAt: nil,
                prerelease: nil,
                draft: nil
            )) {
                check(true, "update invalid current version")
            } else {
                check(false, "update invalid current version")
            }
            if case .invalidVersion = UpdateChecker.evaluate(currentVersion: "1.5.0", release: GitHubRelease(
                tagName: "nightly",
                name: nil,
                htmlURL: URL(string: "https://example.com")!,
                body: nil,
                publishedAt: nil,
                prerelease: nil,
                draft: nil
            )) {
                check(true, "update invalid tag version")
            } else {
                check(false, "update invalid tag version")
            }
            check(
                UpdateChecker.latestReleaseURL.absoluteString == "https://api.github.com/repos/seymer/MiBar/releases/latest",
                "update latest release url"
            )
            check(
                UpdateChecker.releasesPageURL.absoluteString == "https://github.com/seymer/MiBar/releases",
                "update releases page url"
            )
            do {
                _ = try UpdateChecker.parseRelease(data: Data("{}".utf8))
                check(false, "release parse missing fields throws")
            } catch {
                check(true, "release parse missing fields throws")
            }
        }

        // MARK: 多台灯集合与迁移
        do {
            let validToken = "00112233445566778899aabbccddeeff"
            check(LampValidation.isValidToken(validToken), "lamp validation valid token")
            check(!LampValidation.isValidToken("abc"), "lamp validation rejects short token")
            check(!LampValidation.isValidToken("zz112233445566778899aabbccddeeff"), "lamp validation rejects non-hex token")
            check(LampValidation.isValidHost("192.168.1.10"), "lamp validation valid host")
            check(!LampValidation.isValidHost("192.168.1.999"), "lamp validation invalid host")

            let migrated = LampCollection.migratingLegacy(
                host: " 192.168.31.200 ",
                token: validToken.uppercased(),
                model: " XIAOMI.LIGHT.LAMP38 ",
                defaultGroupName: "全部台灯"
            )
            check(migrated?.lamps.count == 1, "lamp migration creates one lamp")
            check(migrated?.groups.count == 1, "lamp migration creates default group")
            check(migrated?.groups.first?.name == "全部台灯", "lamp migration default group name")
            check(migrated?.selectedLampID == migrated?.lamps.first?.id, "lamp migration selects lamp")
            check(migrated?.lamps.first?.host == "192.168.31.200", "lamp migration trims host")
            check(migrated?.lamps.first?.model == "xiaomi.light.lamp38", "lamp migration normalizes model")
            check(migrated?.groups.first?.lampIDs == migrated?.lamps.map(\.id), "lamp migration group contains lamp")

            check(LampCollection.migratingLegacy(host: "", token: validToken, model: "", defaultGroupName: "全部台灯") == nil, "lamp migration rejects empty host")
            check(LampCollection.migratingLegacy(host: "192.168.1.2", token: "bad", model: "", defaultGroupName: "全部台灯") == nil, "lamp migration rejects bad token")

            var collection = migrated!
            let firstID = collection.lamps[0].id
            let second = LampConfiguration(name: "书房", host: "192.168.31.201", model: "yeelink.light.lamp22")
            collection.addLamp(second, defaultGroupName: "全部台灯")
            check(collection.lamps.count == 2, "lamp collection add second lamp")
            check(collection.selectedLampID == firstID, "lamp collection keeps selection when adding")
            check(collection.groups.first?.lampIDs.count == 2, "lamp collection adds new lamp to default group")

            let group = collection.addGroup(name: "  书房组  ", lampIDs: [second.id, second.id, UUID()])
            check(group?.name == "书房组", "lamp group trims name")
            check(group?.lampIDs == [second.id], "lamp group dedupes and filters unknown lamps")
            check(collection.addGroup(name: "   ", lampIDs: []) == nil, "lamp group rejects empty name")

            if var editableGroup = collection.group(id: group!.id) {
                editableGroup.lampIDs = [firstID, second.id]
                collection.updateGroup(editableGroup)
                check(collection.group(id: group!.id)?.lampIDs.count == 2, "lamp group update membership")
                collection.setLamps([second.id, UUID()], inGroup: group!.id)
                check(collection.group(id: group!.id)?.lampIDs == [second.id], "lamp group set lamps sanitizes ids")
            } else {
                check(false, "lamp group lookup")
            }

            let removed = collection.removeLamp(id: second.id)
            check(removed?.id == second.id, "lamp collection remove returns lamp")
            check(collection.lamps.count == 1, "lamp collection remove lamp")
            check(collection.groups.allSatisfy { !$0.lampIDs.contains(second.id) }, "lamp collection remove cleans groups")
            check(collection.selectedLampID == firstID, "lamp collection selection stays valid")

            collection.removeLamp(id: firstID)
            check(collection.lamps.isEmpty && collection.selectedLampID == nil, "lamp collection removes last lamp")

            collection.removeGroup(id: group!.id)
            check(collection.group(id: group!.id) == nil, "lamp collection remove group")

            var roundtrip = migrated!
            roundtrip.ensureValidSelection()
            if let data = try? JSONEncoder().encode(roundtrip),
               let decoded = try? JSONDecoder().decode(LampCollection.self, from: data) {
                check(decoded == roundtrip, "lamp collection codable roundtrip")
            } else {
                check(false, "lamp collection codable roundtrip")
            }
            var invalidSelection = roundtrip
            invalidSelection.selectedLampID = UUID()
            invalidSelection.ensureValidSelection()
            check(invalidSelection.selectedLampID == roundtrip.lamps.first?.id, "lamp collection repairs invalid selection")

            // 分组规范化：合并历史遗留的重复「全部台灯」默认分组，保留用户自建分组
            var duplicatedDefault = migrated!
            let firstLamp = duplicatedDefault.lamps[0]
            let extraLamp = LampConfiguration(name: "书房", host: "192.168.31.201", model: "yeelink.light.lamp22")
            duplicatedDefault.addLamp(extraLamp, defaultGroupName: "全部台灯")
            duplicatedDefault.groups.append(LampGroup(name: "All Lamps", lampIDs: [firstLamp.id, extraLamp.id]))
            let normalizedDefault = duplicatedDefault.normalizeGroups(defaultGroupName: "全部台灯")
            check(normalizedDefault, "lamp group normalization reports change for duplicate default groups")
            check(duplicatedDefault.groups.count == 1, "lamp group normalization merges duplicate default groups")
            check(duplicatedDefault.groups.first?.name == "全部台灯", "lamp group normalization prefers localized default name")
            check(Set(duplicatedDefault.groups.first?.lampIDs ?? []) == Set([firstLamp.id, extraLamp.id]), "lamp group normalization keeps all members")

            var sameNameGroups = migrated!
            let secondLamp = LampConfiguration(name: "卧室", host: "192.168.31.202", model: "yeelink.light.lamp22")
            sameNameGroups.addLamp(secondLamp, defaultGroupName: "全部台灯")
            sameNameGroups.groups.append(LampGroup(name: " 全部台灯 ", lampIDs: [secondLamp.id]))
            check(sameNameGroups.normalizeGroups(defaultGroupName: "全部台灯"), "lamp group normalization reports change for same-name groups")
            check(sameNameGroups.groups.count == 1, "lamp group normalization merges same-name groups")
            check(Set(sameNameGroups.groups.first?.lampIDs ?? []) == Set([sameNameGroups.lamps[0].id, secondLamp.id]), "lamp group normalization unions same-name members")

            var customGroups = migrated!
            let customGroup = customGroups.addGroup(name: "书房", lampIDs: customGroups.lamps.map(\.id))
            check(!customGroups.normalizeGroups(defaultGroupName: "全部台灯"), "lamp group normalization keeps distinct user groups")
            check(customGroups.groups.count == 2 && customGroups.groups.contains(where: { $0.id == customGroup?.id }), "lamp group normalization preserves custom group")
        }

        // MARK: 分组命令规划与执行汇总
        do {
            let lamp38 = LightHardwareModel.profile(for: "xiaomi.light.lamp38")
            let basic = LightProfile(
                colorTemperatureRange: 3_000...6_000,
                modeSiid: 2,
                modePiid: nil,
                modes: [],
                freeModeValue: nil,
                delay: nil
            )
            let idA = UUID()
            let idB = UUID()
            let targets = [
                LampGroupTarget(lampID: idA, profile: lamp38, isOn: true),
                LampGroupTarget(lampID: idB, profile: basic, isOn: true),
            ]

            let powerPlan = LampGroupCommandPlanner.plan(command: .power(false), targets: targets)
            check(powerPlan.count == 2 && powerPlan.allSatisfy { $0.command == .power(false) }, "group plan power all lamps")

            let brightnessHigh = LampGroupCommandPlanner.plan(command: .brightness(150), targets: targets)
            check(brightnessHigh.allSatisfy { $0.command == .brightness(100) }, "group plan brightness clamps high")
            let brightnessLow = LampGroupCommandPlanner.plan(command: .brightness(0), targets: targets)
            check(brightnessLow.allSatisfy { $0.command == .brightness(1) }, "group plan brightness clamps low")

            let ctWarm = LampGroupCommandPlanner.plan(command: .colorTemperature(2_000), targets: targets)
            check(ctWarm.first(where: { $0.lampID == idA })?.command == .colorTemperature(2_700), "group plan ct clamps lamp38 low")
            check(ctWarm.first(where: { $0.lampID == idB })?.command == .colorTemperature(3_000), "group plan ct clamps basic low")
            let ctCool = LampGroupCommandPlanner.plan(command: .colorTemperature(7_000), targets: targets)
            check(ctCool.first(where: { $0.lampID == idA })?.command == .colorTemperature(5_100), "group plan ct clamps lamp38 high")
            check(ctCool.first(where: { $0.lampID == idB })?.command == .colorTemperature(6_000), "group plan ct clamps basic high")

            let modePlan = LampGroupCommandPlanner.plan(command: .mode(2), targets: targets)
            check(modePlan.count == 1 && modePlan.first?.lampID == idA, "group plan mode only supporting lamp")
            let unsupportedModePlan = LampGroupCommandPlanner.plan(command: .mode(99), targets: targets)
            check(unsupportedModePlan.isEmpty, "group plan mode skips unsupported mode")
            check(
                LampGroupCommandPlanner.skippedLampIDs(command: .mode(2), targets: targets) == [idB],
                "group plan reports skipped lamps"
            )

            let delayPlan = LampGroupCommandPlanner.plan(command: .delayOff(minutes: 30), targets: targets)
            check(delayPlan.count == 1 && delayPlan.first?.lampID == idA, "group plan delay only supporting lamp")
            check(delayPlan.first?.command == .delayOff(minutes: 30), "group plan delay minutes")
            let delayOffLamp = [
                LampGroupTarget(lampID: idA, profile: lamp38, isOn: false),
                LampGroupTarget(lampID: idB, profile: basic, isOn: false),
            ]
            check(
                LampGroupCommandPlanner.plan(command: .delayOff(minutes: 30), targets: delayOffLamp).isEmpty,
                "group plan delay skips lamps that are off"
            )
            let cancelPlan = LampGroupCommandPlanner.plan(command: .cancelDelayOff, targets: targets)
            check(cancelPlan.count == 1 && cancelPlan.first?.lampID == idA, "group plan cancel delay only supporting lamp")

            let lamp1 = LightHardwareModel.profile(for: "yeelink.light.lamp1")
            let lamp1Targets = [LampGroupTarget(lampID: idA, profile: lamp1, isOn: true)]
            let lamp1DelayPlan = LampGroupCommandPlanner.plan(command: .delayOff(minutes: 30), targets: lamp1Targets)
            check(lamp1DelayPlan.count == 1 && lamp1DelayPlan.first?.command == .delayOff(minutes: 30), "group plan delay works for legacy lamp1")
            check(LampGroupCommandPlanner.plan(command: .mode(0), targets: lamp1Targets).isEmpty, "group plan skips mode for legacy lamp1")
            let lamp1PresetPlan = LampGroupCommandPlanner.plan(command: .mode(-1), targets: lamp1Targets)
            check(
                lamp1PresetPlan.count == 1 && lamp1PresetPlan.first?.command == .mode(-1),
                "group plan supports preset scene for legacy lamp1"
            )

            var summary = LampGroupExecutionSummary()
            summary.record(lampID: idA, success: true)
            summary.record(lampID: idB, success: false)
            summary.recordSkipped(lampID: UUID())
            summary.record(lampID: idA, success: true)
            check(summary.succeeded == [idA], "group summary dedupes success")
            check(summary.failed == [idB], "group summary records failure")
            check(summary.skipped.count == 1 && summary.total == 3, "group summary skipped and total")
            check(summary.hasPartialFailure, "group summary partial failure flag")
        }

        // MARK: 专注模式策略
        check(FocusModePolicy.plans.count == 5, "focus plans count")
        check(
            FocusModePolicy.plans.allSatisfy { $0.id == $0.focusMinutes && $0.focusMinutes > 0 && $0.restMinutes > 0 },
            "focus plans valid"
        )
        check(FocusModePolicy.plan(id: 999).id == FocusModePolicy.defaultPlanID, "focus plan falls back to default")
        check(FocusModePolicy.plan(id: 45).restMinutes == 10, "focus plan lookup")
        check(FocusModePolicy.formattedRemaining(seconds: 0) == "00:00", "focus timer formats zero")
        check(FocusModePolicy.formattedRemaining(seconds: 59) == "00:59", "focus timer formats seconds")
        check(FocusModePolicy.formattedRemaining(seconds: 1500) == "25:00", "focus timer formats 25 minutes")
        check(FocusModePolicy.formattedRemaining(seconds: -5) == "00:00", "focus timer clamps negative")
        check(
            FocusModePolicy.remainingMinutes(seconds: 0) == 0
                && FocusModePolicy.remainingMinutes(seconds: 1) == 1
                && FocusModePolicy.remainingMinutes(seconds: 61) == 2,
            "focus remaining minutes round up"
        )
        let clampedFocusLighting = FocusModePolicy.focusLighting.clamped(colorTemperatureRange: 2_700...5_100)
        check(
            clampedFocusLighting.brightness == 90 && clampedFocusLighting.colorTemperature == 5_000,
            "focus lighting stays within range"
        )
        let clampedRestLighting = FocusModeLighting(brightness: 150, colorTemperature: 1_500)
            .clamped(colorTemperatureRange: 2_700...6_500)
        check(
            clampedRestLighting.brightness == 100 && clampedRestLighting.colorTemperature == 2_700,
            "focus lighting clamps bounds"
        )

        // MARK: 本机密钥存储（LocalConfigStore）
        do {
            let suiteName = "MiBarTests.LocalConfigStore.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suiteName)!
            defaults.removePersistentDomain(forName: suiteName)
            LocalConfigStore.defaultsForTesting = defaults
            defer {
                LocalConfigStore.defaultsForTesting = nil
                cleanupTestSuite(suiteName, defaults: defaults)
            }

            // 单个 Token 的保存、读取、删除
            LocalConfigStore.saveToken("  legacy-default-token  ")
            check(LocalConfigStore.readToken() == "legacy-default-token", "local store saves and reads token")
            LocalConfigStore.deleteToken()
            check(LocalConfigStore.readToken() == nil, "local store deletes token")

            // 旧版明文 key 迁移
            defaults.set("old-plain-token", forKey: "deviceToken")
            check(LocalConfigStore.readToken() == "old-plain-token", "local store reads legacy plain token")
            check(defaults.string(forKey: "deviceToken") == nil, "legacy plain token key removed after migration")

            // 每灯独立 Token 与旧版 fallback 迁移
            let lampID = UUID()
            let fallbackKey = "deviceToken.\(lampID.uuidString)"
            LocalConfigStore.saveToken("ABCDEF", for: lampID)
            check(LocalConfigStore.readToken(for: lampID) == "abcdef", "per-lamp token saved lowercase")
            LocalConfigStore.deleteToken(for: lampID)
            check(LocalConfigStore.readToken(for: lampID) == nil, "per-lamp token deleted")
            defaults.set("FEDCBA", forKey: fallbackKey)
            check(LocalConfigStore.readToken(for: lampID) == "FEDCBA", "per-lamp legacy token migration reads value")
            check(defaults.string(forKey: fallbackKey) == nil, "per-lamp legacy token key removed")

            // 温湿度计 BindKey 的保存、归一化、旧版明文迁移、删除
            let mac = "aa:bb:cc:dd:ee:ff"
            let normalizedMAC = "AABBCCDDEEFF"
            let bindKey = "00112233445566778899aabbccddeeff"
            LocalConfigStore.saveThermometerBindKey("00112233445566778899AABBCCDDEEFF", for: mac)
            check(
                LocalConfigStore.readThermometerBindKey(for: normalizedMAC) == bindKey,
                "thermometer bindkey saved and normalized"
            )
            LocalConfigStore.deleteThermometerBindKey(for: normalizedMAC)
            check(LocalConfigStore.readThermometerBindKey(for: normalizedMAC).isEmpty, "thermometer bindkey deleted")

            defaults.set(bindKey, forKey: "thermometerBindKey.\(normalizedMAC)")
            check(
                LocalConfigStore.readThermometerBindKey(for: mac) == bindKey,
                "legacy thermometer bindkey migrated"
            )
            check(
                defaults.string(forKey: "thermometerBindKey.\(normalizedMAC)") == nil,
                "legacy thermometer bindkey removed after migration"
            )

            // 配置 JSON 不含 BindKey，读取时从本机存储补全
            let config = ThermometerConfiguration(
                devices: [
                    ThermometerDevice(
                        name: "Desk",
                        mac: normalizedMAC,
                        bindKey: bindKey,
                        modelType: .v3Mini,
                        isPrimary: true
                    )
                ],
                showInMenuBar: true,
                cycleInMenuBar: false
            )
            check(LocalConfigStore.saveThermometerConfig(config), "thermometer config saved")
            let raw = defaults.data(forKey: "thermometerConfig").flatMap { String(data: $0, encoding: .utf8) } ?? ""
            check(!raw.contains(bindKey), "thermometer config plist contains no plaintext bindkey")
            let hydrated = LocalConfigStore.readThermometerConfig()
            check(hydrated.devices.first?.bindKey == bindKey, "read thermometer config hydrates bindkey")
            check(hydrated.showInMenuBar == true, "read thermometer config keeps options")

            // 配置中空 BindKey 不应误删已有本机密钥
            var emptyKeyConfig = config
            emptyKeyConfig.devices[0].bindKey = ""
            check(LocalConfigStore.saveThermometerConfig(emptyKeyConfig), "save thermometer config with empty bindkey")
            check(
                LocalConfigStore.readThermometerBindKey(for: normalizedMAC) == bindKey,
                "empty bindkey config preserves stored key"
            )

            // 旧版含明文 bindKey 的配置 JSON 自动迁移并清掉明文
            let legacyJSON = """
            {"devices":[{"name":"Old","mac":"AABBCCDDEEFF","bindKey":"00112233445566778899aabbccddeeff","isPrimary":true}],"showInMenuBar":false,"cycleInMenuBar":false}
            """
            defaults.set(Data(legacyJSON.utf8), forKey: "thermometerConfig")
            LocalConfigStore.deleteThermometerBindKey(for: normalizedMAC)
            let migrated = LocalConfigStore.readThermometerConfig()
            check(migrated.devices.first?.bindKey == bindKey, "legacy thermometer bindkey config migrated")
            let migratedRaw = defaults.data(forKey: "thermometerConfig").flatMap { String(data: $0, encoding: .utf8) } ?? ""
            check(!migratedRaw.contains(bindKey), "legacy plaintext bindkey removed from config JSON")

            // 删除配置时一并清理密钥
            LocalConfigStore.deleteThermometerConfig()
            check(LocalConfigStore.readThermometerBindKey(for: normalizedMAC).isEmpty, "deleting thermometer config removes bindkey")
            check(LocalConfigStore.readThermometerConfig().devices.isEmpty, "deleting thermometer config clears config")

            // 旧版 keychain* 告警值会被清理
            defaults.set("keychainMigrationFailed", forKey: "pendingStorageWarning")
            check(LocalConfigStore.currentStorageWarning() == nil, "legacy keychain warning ignored")
            check(defaults.string(forKey: "pendingStorageWarning") == nil, "legacy keychain warning cleaned")
        }

        print("----------------------------------------")
        print("Passed: \(passed), Failed: \(failures)")
        if failures > 0 {
            exit(1)
        }
    }
}
