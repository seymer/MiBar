import Foundation
import CommonCrypto

/// 遵循 NIST SP 800-38C 与 RFC 3610 标准的 AES-CCM 认证解密器。
nonisolated enum AESCCM {
    /// 使用 AES-CCM 解密密文并校验认证标签（MIC）。
    ///
    /// - Parameters:
    ///   - key: 16 字节（128 位）AES 密钥
    ///   - nonce: 7 到 13 字节的 Nonce（对于 MiBeacon v4/v5 为 12 字节）
    ///   - ciphertext: 加密的有效载荷
    ///   - tag: 认证标签（MIC），长度通常为 4、6、8 等偶数字节
    ///   - aad: 附加认证数据（Additional Authenticated Data，MiBeacon 通常为 0x11）
    /// - Returns: 解密后的明文数据；若标签校验失败或参数不合法则返回 nil。
    static func decryptAndVerify(
        key: [UInt8],
        nonce: [UInt8],
        ciphertext: [UInt8],
        tag: [UInt8],
        aad: [UInt8]
    ) -> [UInt8]? {
        guard key.count == 16 else { return nil }
        let q = 15 - nonce.count
        guard q >= 2 && q <= 8 else { return nil }
        let t = tag.count
        guard [4, 6, 8, 10, 12, 14, 16].contains(t) else { return nil }

        // 一次创建 ECB 加密器并复用，避免每个 16 字节分组都走一次 CCCrypt 初始化。
        var cryptor: CCCryptorRef?
        let createStatus = key.withUnsafeBytes { keyBuffer in
            CCCryptorCreate(
                CCOperation(kCCEncrypt),
                CCAlgorithm(kCCAlgorithmAES),
                CCOptions(kCCOptionECBMode),
                keyBuffer.baseAddress,
                kCCKeySizeAES128,
                nil,
                &cryptor
            )
        }
        guard createStatus == kCCSuccess, let cryptor else { return nil }
        defer { CCCryptorRelease(cryptor) }

        let blockSize = 16
        return withUnsafeTemporaryAllocation(of: UInt8.self, capacity: blockSize * 4) { scratch -> [UInt8]? in
            guard let input = scratch.baseAddress else { return nil }
            let output = input + blockSize
            let state = input + blockSize * 2
            let stream = input + blockSize * 3

            func encryptBlock() -> Bool {
                var moved = 0
                let status = CCCryptorUpdate(cryptor, input, blockSize, output, blockSize, &moved)
                return status == kCCSuccess && moved == blockSize
            }

            func writeCounterBlock(counter: UInt32) {
                input.initialize(repeating: 0, count: blockSize)
                input[0] = UInt8(q - 1)
                for j in 0..<nonce.count {
                    input[1 + j] = nonce[j]
                }
                var value = counter
                for j in 0..<q {
                    input[blockSize - 1 - j] = UInt8(value & 0xff)
                    value >>= 8
                }
            }

            // 1. CTR 模式解密密文获取明文；S0 同时用于最终 Tag 计算。
            var plaintext = [UInt8](repeating: 0, count: ciphertext.count)
            let numBlocks = (ciphertext.count + blockSize - 1) / blockSize
            for i in 0..<numBlocks {
                writeCounterBlock(counter: UInt32(i + 1))
                guard encryptBlock() else { return nil }
                let start = i * blockSize
                let end = min(start + blockSize, ciphertext.count)
                for k in start..<end {
                    plaintext[k] = ciphertext[k] ^ output[k - start]
                }
            }
            writeCounterBlock(counter: 0)
            guard encryptBlock() else { return nil }
            stream.update(from: output, count: blockSize)

            // 2. CBC-MAC 校验标签计算
            input.initialize(repeating: 0, count: blockSize)
            let hasAad = !aad.isEmpty
            let flags = (hasAad ? 0x40 : 0) | (((t - 2) / 2) << 3) | (q - 1)
            input[0] = UInt8(flags)
            for j in 0..<nonce.count {
                input[1 + j] = nonce[j]
            }
            var pLen = plaintext.count
            for j in 0..<q {
                input[blockSize - 1 - j] = UInt8(pLen & 0xff)
                pLen >>= 8
            }
            guard encryptBlock() else { return nil }
            state.update(from: output, count: blockSize)

            // 处理 AAD
            if hasAad {
                let headerLength = aad.count < 0xff00 ? 2 : 6
                let totalBytes = headerLength + aad.count
                let aadBlocks = (totalBytes + blockSize - 1) / blockSize
                for blockIndex in 0..<aadBlocks {
                    let baseOffset = blockIndex * blockSize
                    for k in 0..<blockSize {
                        let offset = baseOffset + k
                        let aadByte: UInt8
                        if offset < headerLength {
                            if headerLength == 2 {
                                aadByte = offset == 0
                                    ? UInt8((aad.count >> 8) & 0xff)
                                    : UInt8(aad.count & 0xff)
                            } else {
                                switch offset {
                                case 0: aadByte = 0xff
                                case 1: aadByte = 0xfe
                                case 2: aadByte = UInt8((aad.count >> 24) & 0xff)
                                case 3: aadByte = UInt8((aad.count >> 16) & 0xff)
                                case 4: aadByte = UInt8((aad.count >> 8) & 0xff)
                                default: aadByte = UInt8(aad.count & 0xff)
                                }
                            }
                        } else if offset < totalBytes {
                            aadByte = aad[offset - headerLength]
                        } else {
                            aadByte = 0
                        }
                        input[k] = state[k] ^ aadByte
                    }
                    guard encryptBlock() else { return nil }
                    state.update(from: output, count: blockSize)
                }
            }

            // 处理 Plaintext
            if !plaintext.isEmpty {
                let pBlocks = (plaintext.count + blockSize - 1) / blockSize
                for blockIndex in 0..<pBlocks {
                    let baseOffset = blockIndex * blockSize
                    for k in 0..<blockSize {
                        let offset = baseOffset + k
                        let byte = offset < plaintext.count ? plaintext[offset] : 0
                        input[k] = state[k] ^ byte
                    }
                    guard encryptBlock() else { return nil }
                    state.update(from: output, count: blockSize)
                }
            }

            // 3. 校验加密 Tag (S0 ^ Y)
            for k in 0..<t where (state[k] ^ stream[k]) != tag[k] {
                return nil
            }
            return plaintext
        }
    }

    /// Data 版本的便捷解密方法。
    static func decryptAndVerify(
        key: Data,
        nonce: Data,
        ciphertext: Data,
        tag: Data,
        aad: Data
    ) -> Data? {
        guard let decrypted = decryptAndVerify(
            key: Array(key),
            nonce: Array(nonce),
            ciphertext: Array(ciphertext),
            tag: Array(tag),
            aad: Array(aad)
        ) else {
            return nil
        }
        return Data(decrypted)
    }
}
