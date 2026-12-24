import CommonCrypto
import Foundation

/// 纯逻辑核心路径基准（不依赖 SwiftUI / Observation 宏，可在命令行直接编译运行）。
/// 优化前后必须使用同一脚本、同一迭代次数；结果输出 ns/op 与相对基线的倍率。
@main
@MainActor
struct CoreBench {
    struct Result {
        let name: String
        let iterations: Int
        let seconds: Double

        var nsPerOp: Double { seconds * 1_000_000_000.0 / Double(iterations) }
        var opsPerSecond: Double { Double(iterations) / seconds }
    }

    private static var checksum = 0

    static func main() async throws {
        var results: [Result] = []

        func measure(_ name: String, iterations: Int, _ body: () throws -> Int) rethrows {
            // 预热一次，避免首次调用/懒加载影响计时。
            _ = try body()
            let start = DispatchTime.now().uptimeNanoseconds
            var local = 0
            for _ in 0..<iterations {
                local &+= try body()
            }
            let end = DispatchTime.now().uptimeNanoseconds
            checksum &+= local
            let seconds = Double(end - start) / 1_000_000_000.0
            results.append(Result(name: name, iterations: iterations, seconds: seconds))
        }

        // MARK: 1. 十六进制 / MAC 字符串编解码（BLE 去重与广播解析高频路径）
        let sampleBytes = Data([0x00, 0x11, 0x22, 0xAA, 0xBB, 0xCC, 0xDD, 0xEE, 0xFF, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07])
        measure("data.hexString", iterations: 200_000) {
            sampleBytes.hexString.utf8.count
        }

        let hexInput = "001122aabbccddeeff01020304050607"
        measure("Data(hexString:)", iterations: 200_000) {
            Data(hexString: hexInput)?.count ?? 0
        }

        let macInput = "A4:C1:38:64:50:EC"
        measure("MAC normalize", iterations: 200_000) {
            macInput.normalizedMACAddress.utf8.count
        }

        // MARK: 2. miIO 加密与数据包编解码
        let token = Data(hexString: "00112233445566778899aabbccddeeff")!
        let plaintext = Data("{\"id\":1,\"method\":\"get_properties\",\"params\":[]}".utf8)
        try measure("MiIOCrypto encrypt+decrypt", iterations: 20_000) {
            let encrypted = try MiIOCrypto.encrypt(plaintext, token: token)
            let decrypted = try MiIOCrypto.decrypt(encrypted, token: token)
            return decrypted.count
        }

        let responsePayload = Data("{\"id\":1,\"result\":[]}".utf8)
        try measure("MiIOPacket build+parse", iterations: 10_000) {
            let packet = try MiIOPacket.buildCommand(
                payload: responsePayload,
                token: token,
                deviceID: 0x1122_3344,
                timestamp: 0x0102_0304
            )
            let response = try MiIOPacket.parseResponse(packet, token: token)
            return response.id ?? 0
        }

        // MARK: 3. MiBeacon AES-CCM 解密与完整广播解析
        let beaconKey = Data(hexString: "00112233445566778899aabbccddeeff")!
        let macHex = "A4C1386450EC"
        let macBytes = Data(hexString: macHex)!
        let macReversed = [UInt8](macBytes.reversed())
        let productID: UInt16 = 0x2832
        let productIDBytes: [UInt8] = [UInt8(productID & 0xff), UInt8(productID >> 8)]
        let frameCounter: UInt8 = 7
        let counter: [UInt8] = [0x01, 0x02, 0x03]
        let beaconPlaintext: [UInt8] = [
            0x04, 0x10, 0x02, 0xEB, 0x00, // 温度 23.5°C
            0x06, 0x10, 0x02, 0x08, 0x02, // 湿度 52.0%
        ]
        let nonce = macReversed + productIDBytes + [frameCounter] + counter
        let sealed = sealCCM(
            key: [UInt8](beaconKey),
            nonce: nonce,
            plaintext: beaconPlaintext,
            aad: [0x11],
            tagLength: 4
        )
        guard let decrypted = AESCCM.decryptAndVerify(
            key: [UInt8](beaconKey),
            nonce: nonce,
            ciphertext: sealed.ciphertext,
            tag: sealed.tag,
            aad: [0x11]
        ), decrypted == beaconPlaintext else {
            print("FATAL: benchmark CCM fixture invalid")
            exit(1)
        }

        measure("AESCCM decryptAndVerify", iterations: 50_000) {
            AESCCM.decryptAndVerify(
                key: [UInt8](beaconKey),
                nonce: nonce,
                ciphertext: sealed.ciphertext,
                tag: sealed.tag,
                aad: [0x11]
            )?.count ?? 0
        }

        var frame = Data([0x58, 0x50]) // frameControl: v5 + mac + object + encrypted
        frame.append(contentsOf: productIDBytes)
        frame.append(frameCounter)
        frame.append(contentsOf: macReversed)
        frame.append(contentsOf: sealed.ciphertext)
        frame.append(contentsOf: counter)
        frame.append(contentsOf: sealed.tag)
        let candidates: [String: Data] = [macHex: beaconKey]
        guard let parsed = MiBeaconParser.parseMulti(serviceData: frame, candidateDevices: candidates),
              parsed.mac == macHex,
              parsed.reading.temperature == 23.5,
              parsed.reading.humidity == 52.0 else {
            print("FATAL: benchmark MiBeacon fixture invalid")
            exit(1)
        }

        measure("MiBeacon parseMulti (encrypted)", iterations: 20_000) {
            MiBeaconParser.parseMulti(serviceData: frame, candidateDevices: candidates)?.reading.battery == nil ? 1 : 0
        }

        // MARK: 4. MIoT 规格 JSON 解析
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
        let specData = Data(minimalSpecJSON.utf8)
        try measure("MiIOSpec parseProfile", iterations: 1_000) {
            (try MiIOSpecParser.parseProfile(from: specData, model: "example.light.bulb1")) == nil ? 0 : 1
        }

        // MARK: 5. 历史统计与导出
        let baseDate = Date(timeIntervalSince1970: 1_780_000_000)
        let historyRecords: [ThermometerHistoryRecord] = (0..<5_000).map { index in
            ThermometerHistoryRecord(
                id: "bench-\(index)",
                timestamp: baseDate.addingTimeInterval(Double(index) * 60),
                deviceMAC: macHex,
                temperature: 20.0 + Double(index % 100) / 10.0,
                humidity: 40.0 + Double(index % 300) / 10.0,
                battery: 80
            )
        }
        let historyStore = ThermometerHistoryStore()
        measure("History stats (5000 records)", iterations: 300) {
            historyStore.stats(from: historyRecords).count
        }

        let exportRecords = Array(historyRecords.prefix(500))
        measure("History CSV export (500 records)", iterations: 50) {
            ThermometerHistoryExporter.csv(records: exportRecords, deviceName: "书桌", deviceMAC: macHex).utf8.count
        }

        // MARK: 输出
        print("checksum=\(checksum)")
        print(String(format: "%-34s %12s %12s %10s", ("benchmark" as NSString).utf8String!, ("ns/op" as NSString).utf8String!, ("ops/s" as NSString).utf8String!, ("iters" as NSString).utf8String!))
        for result in results {
            print(String(
                format: "%-34s %12.1f %12.0f %10d",
                (result.name as NSString).utf8String!,
                result.nsPerOp,
                result.opsPerSecond,
                result.iterations
            ))
        }
    }

    // MARK: - Benchmark-only AES-CCM seal helper

    private static func aesBlock(_ block: [UInt8], key: [UInt8]) -> [UInt8] {
        var output = [UInt8](repeating: 0, count: 16)
        var length = 0
        _ = CCCrypt(
            CCOperation(kCCEncrypt),
            CCAlgorithm(kCCAlgorithmAES),
            CCOptions(kCCOptionECBMode),
            key, key.count,
            nil,
            block, 16,
            &output, 16,
            &length
        )
        return output
    }

    private static func xor(_ lhs: [UInt8], _ rhs: [UInt8]) -> [UInt8] {
        zip(lhs, rhs).map(^)
    }

    private static func sealCCM(
        key: [UInt8],
        nonce: [UInt8],
        plaintext: [UInt8],
        aad: [UInt8],
        tagLength: Int
    ) -> (ciphertext: [UInt8], tag: [UInt8]) {
        let q = 15 - nonce.count
        let blocks = (plaintext.count + 15) / 16
        var ciphertext = [UInt8](repeating: 0, count: plaintext.count)
        var s0: [UInt8] = []

        for index in 0...blocks {
            var counterBlock = [UInt8](repeating: 0, count: 16)
            counterBlock[0] = UInt8(q - 1)
            counterBlock.replaceSubrange(1..<(1 + nonce.count), with: nonce)
            for j in 0..<q {
                counterBlock[15 - j] = UInt8((index >> (j * 8)) & 0xff)
            }
            let stream = aesBlock(counterBlock, key: key)
            if index == 0 {
                s0 = stream
            } else {
                let start = (index - 1) * 16
                let end = min(start + 16, plaintext.count)
                for k in start..<end {
                    ciphertext[k] = plaintext[k] ^ stream[k - start]
                }
            }
        }

        var b0 = [UInt8](repeating: 0, count: 16)
        let flags = (aad.isEmpty ? 0 : 0x40) | (((tagLength - 2) / 2) << 3) | (q - 1)
        b0[0] = UInt8(flags)
        b0.replaceSubrange(1..<(1 + nonce.count), with: nonce)
        for j in 0..<q {
            b0[15 - j] = UInt8((plaintext.count >> (j * 8)) & 0xff)
        }
        var state = aesBlock(b0, key: key)

        if !aad.isEmpty {
            var aadBlock = [UInt8](repeating: 0, count: 16)
            aadBlock[0] = UInt8((aad.count >> 8) & 0xff)
            aadBlock[1] = UInt8(aad.count & 0xff)
            aadBlock.replaceSubrange(2..<(2 + aad.count), with: aad)
            state = aesBlock(xor(state, aadBlock), key: key)
        }

        var padded = plaintext
        while padded.count % 16 != 0 { padded.append(0) }
        if !padded.isEmpty {
            for blockIndex in 0..<(padded.count / 16) {
                let block = Array(padded[(blockIndex * 16)..<((blockIndex + 1) * 16)])
                state = aesBlock(xor(state, block), key: key)
            }
        }
        let tag = zip(state.prefix(tagLength), s0.prefix(tagLength)).map(^)
        return (ciphertext, tag)
    }
}
