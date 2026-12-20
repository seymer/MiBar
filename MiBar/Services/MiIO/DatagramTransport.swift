import Darwin
import Foundation
import os.log

private nonisolated let logger = Logger(subsystem: "MiBar", category: "DatagramTransport")

nonisolated enum DatagramTransportError: LocalizedError, Sendable {
    case invalidAddress
    case socketFailure(String)
    case timeout

    /// 返回适合界面展示的 UDP 通信错误说明。
    var errorDescription: String? {
        switch self {
        case .invalidAddress:
            return String(localized: "请输入有效的 IPv4 地址")
        case let .socketFailure(message):
            return String(localized: "局域网通信失败：\(message)")
        case .timeout:
            return String(localized: "台灯没有响应，请检查 IP、token 和同一局域网")
        }
    }
}

/// 局域网广播发现收到的单条设备响应。
nonisolated struct BroadcastResponse: Sendable, Equatable {
    let host: String
    let data: Data
}

nonisolated enum DatagramTransport {
    /// 将 `inet_ntop` 写入的 CChar 缓冲区解码为 IPv4 字符串。
    private static func ipv4String(_ buffer: [CChar]) -> String {
        String(decoding: buffer.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    /// 在独立 GCD 后台队列执行一次阻塞式 UDP 请求并等待单个响应，避免阻塞 Swift 协作线程池。
    static func exchange(_ payload: Data, host: String, port: UInt16 = 54_321, timeout: TimeInterval = 3) async throws -> Data {
        logger.debug("🌐 [UDP] 准备发送数据到 \(host):\(port)，字节数: \(payload.count)")
        try Task.checkCancellation()
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let data = try exchangeBlocking(payload, host: host, port: port, timeout: timeout)
                    continuation.resume(returning: data)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    /// 向本机所有 IPv4 网卡的广播地址发送同一 UDP 负载，并在超时窗口内收集多个设备的响应。
    static func broadcast(_ payload: Data, port: UInt16 = 54_321, timeout: TimeInterval = 1.5) async throws -> [BroadcastResponse] {
        logger.debug("📡 [UDP] 准备局域网广播发现，字节数: \(payload.count)")
        try Task.checkCancellation()
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let responses = try broadcastBlocking(payload, port: port, timeout: timeout)
                    continuation.resume(returning: responses)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    /// 使用 POSIX socket 执行带接收超时的 UDP 往返。
    private static func exchangeBlocking(_ payload: Data, host: String, port: UInt16, timeout: TimeInterval) throws -> Data {
        let descriptor = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard descriptor >= 0 else {
            let err = socketError()
            logger.error("❌ [UDP] Socket 创建失败: \(err.localizedDescription)")
            throw err
        }
        defer { close(descriptor) }

        var receiveTimeout = timeval(
            tv_sec: Int(timeout),
            tv_usec: Int32((timeout - floor(timeout)) * 1_000_000)
        )
        guard setsockopt(
            descriptor,
            SOL_SOCKET,
            SO_RCVTIMEO,
            &receiveTimeout,
            socklen_t(MemoryLayout<timeval>.size)
        ) == 0 else {
            let err = socketError()
            logger.error("❌ [UDP] 设置 SO_RCVTIMEO 失败: \(err.localizedDescription)")
            throw err
        }

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        guard host.withCString({ inet_pton(AF_INET, $0, &address.sin_addr) }) == 1 else {
            logger.error("❌ [UDP] 无效的目标 IPv4 地址: \(host)")
            throw DatagramTransportError.invalidAddress
        }

        let sent = payload.withUnsafeBytes { buffer in
            withUnsafePointer(to: &address) { addressPointer in
                addressPointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { socketAddress in
                    sendto(
                        descriptor,
                        buffer.baseAddress,
                        buffer.count,
                        0,
                        socketAddress,
                        socklen_t(MemoryLayout<sockaddr_in>.size)
                    )
                }
            }
        }
        guard sent == payload.count else {
            let err = socketError()
            logger.error("❌ [UDP] 发送失败，已发送 \(sent)/\(payload.count): \(err.localizedDescription)")
            throw err
        }

        var buffer = [UInt8](repeating: 0, count: 4_096)
        let received = recv(descriptor, &buffer, buffer.count, 0)
        if received < 0, errno == EAGAIN || errno == EWOULDBLOCK {
            logger.warning("⏱️ [UDP] 接收超时 (超过 \(timeout)s)，目标: \(host):\(port)")
            throw DatagramTransportError.timeout
        }
        guard received >= 0 else {
            let err = socketError()
            logger.error("❌ [UDP] 接收数据失败: \(err.localizedDescription)")
            throw err
        }
        logger.debug("✅ [UDP] 成功从 \(host) 收到 \(received) 字节响应")
        return Data(buffer.prefix(received))
    }

    /// 阻塞式广播发送并收集响应：向每个广播地址发送一次，然后持续接收直到超时或达到响应上限。
    private static func broadcastBlocking(_ payload: Data, port: UInt16, timeout: TimeInterval) throws -> [BroadcastResponse] {
        let targets = broadcastAddresses()
        guard !targets.isEmpty else { throw DatagramTransportError.invalidAddress }

        let descriptor = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard descriptor >= 0 else {
            let err = socketError()
            logger.error("❌ [UDP] 广播 Socket 创建失败: \(err.localizedDescription)")
            throw err
        }
        defer { close(descriptor) }

        var enable: Int32 = 1
        guard setsockopt(
            descriptor,
            SOL_SOCKET,
            SO_BROADCAST,
            &enable,
            socklen_t(MemoryLayout<Int32>.size)
        ) == 0 else {
            let err = socketError()
            logger.error("❌ [UDP] 设置 SO_BROADCAST 失败: \(err.localizedDescription)")
            throw err
        }

        var lastSendError: Error?
        var sentAny = false
        for target in targets {
            var address = sockaddr_in()
            address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            address.sin_family = sa_family_t(AF_INET)
            address.sin_port = port.bigEndian
            guard target.withCString({ inet_pton(AF_INET, $0, &address.sin_addr) }) == 1 else { continue }
            let sent = payload.withUnsafeBytes { buffer in
                withUnsafePointer(to: &address) { addressPointer in
                    addressPointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { socketAddress in
                        sendto(
                            descriptor,
                            buffer.baseAddress,
                            buffer.count,
                            0,
                            socketAddress,
                            socklen_t(MemoryLayout<sockaddr_in>.size)
                        )
                    }
                }
            }
            if sent == payload.count {
                sentAny = true
            } else {
                lastSendError = socketError()
            }
        }
        guard sentAny else {
            throw lastSendError ?? DatagramTransportError.socketFailure(String(localized: "广播发送失败"))
        }

        var responses: [BroadcastResponse] = []
        var seenHosts = Set<String>()
        let deadline = Date().addingTimeInterval(timeout)
        while responses.count < 32 {
            let remaining = deadline.timeIntervalSinceNow
            guard remaining > 0 else { break }

            var pollDescriptor = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
            let ready = poll(&pollDescriptor, 1, Int32(max(remaining * 1000, 1)))
            if ready < 0 {
                if errno == EINTR { continue }
                break
            }
            if ready == 0 { break }

            var sender = sockaddr_in()
            var senderLength = socklen_t(MemoryLayout<sockaddr_in>.size)
            var buffer = [UInt8](repeating: 0, count: 1_024)
            let received = withUnsafeMutablePointer(to: &sender) { senderPointer in
                senderPointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { socketAddress in
                    recvfrom(descriptor, &buffer, buffer.count, 0, socketAddress, &senderLength)
                }
            }
            guard received > 0 else { continue }

            var senderAddress = sender.sin_addr
            var hostBuffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            guard inet_ntop(AF_INET, &senderAddress, &hostBuffer, socklen_t(INET_ADDRSTRLEN)) != nil else { continue }
            let host = ipv4String(hostBuffer)
            guard seenHosts.insert(host).inserted else { continue }
            responses.append(BroadcastResponse(host: host, data: Data(buffer.prefix(received))))
        }
        logger.info("📡 [UDP] 广播发现完成，收到 \(responses.count) 个设备响应")
        return responses
    }

    /// 收集本机所有活跃 IPv4 网卡的广播地址，并补充受限广播地址。
    private static func broadcastAddresses() -> [String] {
        var results: [String] = []
        var pointer: UnsafeMutablePointer<ifaddrs>?
        if getifaddrs(&pointer) == 0, let first = pointer {
            defer { freeifaddrs(pointer) }
            for entry in sequence(first: first, next: { $0.pointee.ifa_next }) {
                let flags = Int32(entry.pointee.ifa_flags)
                guard (flags & IFF_UP) != 0,
                      (flags & IFF_BROADCAST) != 0,
                      (flags & IFF_LOOPBACK) == 0 else { continue }
                let name = String(cString: entry.pointee.ifa_name)
                guard !name.hasPrefix("utun"), !name.hasPrefix("awdl"), !name.hasPrefix("llw") else { continue }
                guard let address = entry.pointee.ifa_addr,
                      let netmask = entry.pointee.ifa_netmask,
                      address.pointee.sa_family == UInt8(AF_INET),
                      netmask.pointee.sa_family == UInt8(AF_INET) else { continue }

                let ip = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                    UInt32(bigEndian: $0.pointee.sin_addr.s_addr)
                }
                let mask = netmask.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                    UInt32(bigEndian: $0.pointee.sin_addr.s_addr)
                }
                guard ip != 0, mask != 0 else { continue }
                let broadcast = ip | ~mask
                var addressIn = in_addr(s_addr: broadcast.bigEndian)
                var hostBuffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                guard inet_ntop(AF_INET, &addressIn, &hostBuffer, socklen_t(INET_ADDRSTRLEN)) != nil else { continue }
                let host = ipv4String(hostBuffer)
                if !results.contains(host) {
                    results.append(host)
                }
            }
        }
        if !results.contains("255.255.255.255") {
            results.append("255.255.255.255")
        }
        return results
    }

    /// 将当前 errno 转换为可读的 socket 错误。
    private static func socketError() -> DatagramTransportError {
        DatagramTransportError.socketFailure(String(cString: strerror(errno)))
    }
}

