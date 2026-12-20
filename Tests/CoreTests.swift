import AppKit
import Carbon.HIToolbox
import Darwin
import Foundation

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

        let unknown = LightHardwareModel.profile(for: "some.unknown.light")
        check(unknown.colorTemperatureRange == 2_700...6_500, "unknown profile default range")
        check(unknown.modes.isEmpty && unknown.delay == nil && !unknown.supportsModes, "unknown profile has no modes/delay")
        check(LightHardwareModel.displayName(for: "XIAOMI.LIGHT.LAMP38") == "米家台灯2 清视版", "model display name normalizes case")
        check(LightHardwareModel.supportedIdentifiers.contains("xiaomi.light.lamp38"), "supported identifiers contains lamp38")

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

        print("----------------------------------------")
        print("Passed: \(passed), Failed: \(failures)")
        if failures > 0 {
            exit(1)
        }
    }
}
