import Foundation
import os.log

private nonisolated let logger = Logger(subsystem: "MiBar", category: "MiIODeviceDiscovery")

/// 局域网内通过 miIO Hello 广播发现的设备。
nonisolated struct DiscoveredMiIODevice: Sendable, Equatable {
    let host: String
    let deviceID: UInt32
}

/// 局域网 miIO 设备发现：广播 Hello 收集候选 IP，再用 Token 探测确认目标台灯。
nonisolated enum MiIODeviceDiscovery {
    /// 广播发现局域网内响应 miIO Hello 的设备（按 IP 去重）。
    static func discoverDevices(timeout: TimeInterval = 1.5) async -> [DiscoveredMiIODevice] {
        do {
            let responses = try await DatagramTransport.broadcast(MiIOPacket.hello, timeout: timeout)
            var devices: [DiscoveredMiIODevice] = []
            for response in responses {
                guard let handshake = try? MiIOPacket.parseHandshake(response.data) else { continue }
                guard !devices.contains(where: { $0.host == response.host }) else { continue }
                devices.append(DiscoveredMiIODevice(host: response.host, deviceID: handshake.deviceID))
            }
            logger.info("🔎 [Discovery] 收到 \(responses.count) 个广播响应，解析出 \(devices.count) 台设备")
            return devices
        } catch {
            logger.warning("⚠️ [Discovery] 局域网广播失败: \(error.localizedDescription)")
            return []
        }
    }

    /// 在局域网内查找当前 Token 对应的台灯，返回可用 IP；找不到返回 nil。
    static func findLamp(
        tokenHex: String,
        expectedModel: String?,
        timeout: TimeInterval = 1.5
    ) async -> String? {
        let devices = await discoverDevices(timeout: timeout)
        guard !devices.isEmpty else { return nil }
        let normalizedExpected = expectedModel?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased() ?? ""

        return await withTaskGroup(of: String?.self) { group in
            for device in devices {
                group.addTask {
                    guard let client = try? MiIOClient(host: device.host, tokenHex: tokenHex, timeout: 1.5) else {
                        return nil
                    }
                    guard let info = try? await client.getDeviceInfo() else { return nil }
                    let detectedModel = info.model?
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                        .lowercased() ?? ""
                    if !normalizedExpected.isEmpty,
                       !detectedModel.isEmpty,
                       detectedModel != normalizedExpected {
                        return nil
                    }
                    return device.host
                }
            }
            for await result in group {
                if let host = result {
                    group.cancelAll()
                    return host
                }
            }
            return nil
        }
    }
}
