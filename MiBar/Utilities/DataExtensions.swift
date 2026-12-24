import Darwin
import Foundation

extension Data {
    /// 从偶数长度的十六进制字符串创建二进制数据（仅接受 0-9、a-f、A-F）。
    nonisolated init?(hexString: String) {
        guard let data = Self.parseHexString(hexString) else { return nil }
        self = data
    }

    private nonisolated static func parseHexString(_ hexString: String) -> Data? {
        // 常见的纯十六进制字符串（无首尾空白）跳过 trimmingCharacters 的额外分配。
        let needsTrim: Bool = {
            guard let first = hexString.unicodeScalars.first,
                  let last = hexString.unicodeScalars.last else { return false }
            return first.properties.isWhitespace || last.properties.isWhitespace
        }()
        let normalized = needsTrim ? hexString.trimmingCharacters(in: .whitespacesAndNewlines) : hexString
        let utf8 = normalized.utf8
        guard utf8.count.isMultiple(of: 2), utf8.count <= Int.max / 2 else { return nil }

        let byteCount = utf8.count / 2
        guard let result = utf8.withContiguousStorageIfAvailable({ buffer -> Data? in
            guard let base = buffer.baseAddress else { return Data() }
            var nonASCII = false
            for index in stride(from: 0, to: buffer.count, by: 2) {
                let highByte = base[index]
                let lowByte = base[index + 1]
                if (highByte | lowByte) & 0x80 != 0 {
                    nonASCII = true
                    break
                }
            }
            if nonASCII {
                return parseUnicodeHexFallback(normalized)
            }
            let out = [UInt8](unsafeUninitializedCapacity: byteCount) { outBuffer, initializedCount in
                var outIndex = 0
                for index in stride(from: 0, to: buffer.count, by: 2) {
                    let high = hexNibble(base[index])
                    let low = hexNibble(base[index + 1])
                    guard high != 0xFF, low != 0xFF else { return }
                    outBuffer[outIndex] = (high << 4) | low
                    outIndex += 1
                }
                initializedCount = outIndex
            }
            guard out.count == byteCount else { return nil }
            return Data(out)
        }) else {
            return parseHexSlow(normalized)
        }
        return result
    }

    private nonisolated static func parseHexSlow(_ normalized: String) -> Data? {
        let utf8 = normalized.utf8
        guard utf8.count.isMultiple(of: 2) else { return nil }
        var bytes = [UInt8]()
        bytes.reserveCapacity(utf8.count / 2)
        var high: UInt8 = 0
        var expectingHigh = true
        for byte in utf8 {
            if byte >= 0x80 { return parseUnicodeHexFallback(normalized) }
            let nibble = hexNibble(byte)
            guard nibble != 0xFF else { return nil }
            if expectingHigh {
                high = nibble
                expectingHigh = false
            } else {
                bytes.append((high << 4) | nibble)
                expectingHigh = true
            }
        }
        guard expectingHigh else { return nil }
        return Data(bytes)
    }

    /// 返回十六进制半字节；非法字符返回 0xFF（半字节 0...15 与 0xFF 不冲突）。
    private nonisolated static func hexNibble(_ byte: UInt8) -> UInt8 {
        switch byte {
        case 0x30...0x39: return byte - 0x30
        case 0x41...0x46: return byte - 0x37
        case 0x61...0x66: return byte - 0x57
        default: return 0xFF
        }
    }

    private nonisolated static func parseUnicodeHexFallback(_ normalized: String) -> Data? {
        guard normalized.count.isMultiple(of: 2),
              normalized.allSatisfy({ $0.isHexDigit }) else { return nil }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(normalized.count / 2)
        var index = normalized.startIndex
        while index < normalized.endIndex {
            let nextIndex = normalized.index(index, offsetBy: 2)
            guard let byte = UInt8(normalized[index..<nextIndex], radix: 16) else { return nil }
            bytes.append(byte)
            index = nextIndex
        }
        return Data(bytes)
    }

    /// 将二进制数据输出为小写十六进制字符串。
    nonisolated var hexString: String {
        let count = self.count
        guard count > 0 else { return "" }
        return String(unsafeUninitializedCapacity: count * 2) { buffer in
            guard let base = buffer.baseAddress else { return 0 }
            withUnsafeBytes { raw in
                let bytes = raw.bindMemory(to: UInt8.self)
                var offset = 0
                for index in 0..<count {
                    let byte = bytes[index]
                    let high = byte >> 4
                    let low = byte & 0x0F
                    base[offset] = high < 10 ? high + 0x30 : high + 0x57
                    base[offset + 1] = low < 10 ? low + 0x30 : low + 0x57
                    offset += 2
                }
            }
            return count * 2
        }
    }

    /// 追加一个大端序 16 位整数。
    nonisolated mutating func appendBigEndian(_ value: UInt16) {
        append(UInt8((value >> 8) & 0xff))
        append(UInt8(value & 0xff))
    }

    /// 追加一个大端序 32 位整数。
    nonisolated mutating func appendBigEndian(_ value: UInt32) {
        append(UInt8((value >> 24) & 0xff))
        append(UInt8((value >> 16) & 0xff))
        append(UInt8((value >> 8) & 0xff))
        append(UInt8(value & 0xff))
    }

    /// 从指定位置读取大端序 16 位整数。
    nonisolated func readUInt16(at offset: Int) -> UInt16? {
        guard offset >= 0, count >= offset + 2 else { return nil }
        return (UInt16(self[offset]) << 8) | UInt16(self[offset + 1])
    }

    /// 从指定位置读取大端序 32 位整数。
    nonisolated func readUInt32(at offset: Int) -> UInt32? {
        guard offset >= 0, count >= offset + 4 else { return nil }
        return (UInt32(self[offset]) << 24)
            | (UInt32(self[offset + 1]) << 16)
            | (UInt32(self[offset + 2]) << 8)
            | UInt32(self[offset + 3])
    }
}

extension String {
    /// 校验是否为合法 IPv4 地址（忽略首尾空白）。
    nonisolated var isValidIPv4Address: Bool {
        let value = trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return false }
        var address = in_addr()
        return value.withCString { inet_pton(AF_INET, $0, &address) } == 1
    }

    /// 规范化 MAC 地址为 12 位大写十六进制字符串（去除冒号、连字符与空白）。
    nonisolated var normalizedMACAddress: String {
        let count = utf8.count
        guard count > 0 else { return "" }
        var hasNonASCII = false
        let result = String(unsafeUninitializedCapacity: count) { buffer in
            guard let base = buffer.baseAddress else { return 0 }
            var outCount = 0
            for byte in utf8 {
                switch byte {
                case 0x30...0x39, 0x41...0x46:
                    base[outCount] = byte
                    outCount += 1
                case 0x61...0x66:
                    base[outCount] = byte - 0x20
                    outCount += 1
                case 0x80...0xFF:
                    hasNonASCII = true
                    return 0
                default:
                    continue
                }
            }
            return outCount
        }
        if hasNonASCII {
            return uppercased().filter { ("0"..."9").contains($0) || ("A"..."F").contains($0) }
        }
        return result
    }

    /// 将 12 位规范化 MAC 地址格式化为冒号分隔形式（如 `AA:BB:CC:DD:EE:FF`）；长度不足时返回原值。
    nonisolated var formattedMACAddress: String {
        let clean = normalizedMACAddress
        guard clean.count == 12 else { return self }
        var parts: [String] = []
        parts.reserveCapacity(6)
        for i in stride(from: 0, to: 12, by: 2) {
            let start = clean.index(clean.startIndex, offsetBy: i)
            let end = clean.index(start, offsetBy: 2)
            parts.append(String(clean[start..<end]))
        }
        return parts.joined(separator: ":")
    }

    /// 规范化十六进制密钥为小写十六进制字符。
    nonisolated var normalizedHexKey: String {
        let count = utf8.count
        guard count > 0 else { return "" }
        var hasNonASCII = false
        let result = String(unsafeUninitializedCapacity: count) { buffer in
            guard let base = buffer.baseAddress else { return 0 }
            var outCount = 0
            for byte in utf8 {
                switch byte {
                case 0x30...0x39, 0x61...0x66:
                    base[outCount] = byte
                    outCount += 1
                case 0x41...0x46:
                    base[outCount] = byte + 0x20
                    outCount += 1
                case 0x80...0xFF:
                    hasNonASCII = true
                    return 0
                default:
                    continue
                }
            }
            return outCount
        }
        if hasNonASCII {
            return lowercased().filter { ("0"..."9").contains($0) || ("a"..."f").contains($0) }
        }
        return result
    }
}
