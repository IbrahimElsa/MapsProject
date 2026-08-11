//
//  TracerouteEngine.swift
//  MapsProject
//
//  A traceroute implementation for iOS that works inside the app sandbox.
//
//  Classic traceroute needs raw sockets (root only). Instead we use a
//  SOCK_DGRAM / IPPROTO_ICMP "ping socket" — the same kind Apple's SimplePing
//  sample uses — which requires no special entitlement. We send ICMP Echo
//  Requests with an increasing IP_TTL and read back either an ICMP
//  Time-Exceeded (type 11) from an intermediate router or an Echo Reply
//  (type 0) from the destination.
//
//  IPv4 only for v1.
//

import Foundation
import Darwin

/// Discovers the network path to a host by sweeping the IP TTL and reading the
/// ICMP responses from each hop. Results are delivered incrementally.
actor TracerouteEngine {

    /// Errors that abort a trace before any hops can be produced.
    enum TraceError: Error, Equatable {
        case cannotResolveHost
        case cannotCreateSocket(Int32)
    }

    /// Begins a trace and returns an `AsyncStream` that yields one `Hop` per
    /// TTL as responses arrive. The stream finishes when the destination is
    /// reached, `maxHops` is exhausted, or the consuming task is cancelled.
    ///
    /// - Note: Blocking socket I/O runs on a detached task so it never stalls
    ///   the actor's executor or the cooperative thread pool.
    nonisolated func trace(host: String,
                           maxHops: Int = 30,
                           timeout: TimeInterval = 2) -> AsyncStream<Hop> {
        AsyncStream(bufferingPolicy: .unbounded) { continuation in
            let worker = Task.detached(priority: .userInitiated) {
                Self.runBlocking(host: host,
                                 maxHops: maxHops,
                                 timeout: timeout,
                                 continuation: continuation)
            }
            continuation.onTermination = { _ in worker.cancel() }
        }
    }

    // MARK: - Core loop

    private static func runBlocking(host: String,
                                    maxHops: Int,
                                    timeout: TimeInterval,
                                    continuation: AsyncStream<Hop>.Continuation) {
        // Resolve the destination to an IPv4 address.
        guard let destAddr = resolveIPv4(host: host) else {
            continuation.finish()
            return
        }
        let destIP = ipString(from: destAddr.sin_addr)

        // Create the unprivileged ICMP datagram socket.
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_ICMP)
        guard fd >= 0 else {
            continuation.finish()
            return
        }
        defer { close(fd) }

        let identifier = UInt16(truncatingIfNeeded: getpid())

        for ttl in 1...maxHops {
            if Task.isCancelled { break }

            var ttlVar = Int32(ttl)
            setsockopt(fd, IPPROTO_IP, IP_TTL, &ttlVar, socklen_t(MemoryLayout<Int32>.size))

            let packet = makeEchoRequest(identifier: identifier, sequence: UInt16(ttl))
            let sendTime = Date()

            var mutableDest = destAddr
            let sent = packet.withUnsafeBytes { raw -> Int in
                withUnsafePointer(to: &mutableDest) { destPtr in
                    destPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                        sendto(fd, raw.baseAddress, raw.count, 0,
                               sa, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
            }
            guard sent >= 0 else {
                continuation.yield(Hop(ttl: ttl, ipAddress: nil))
                continue
            }

            let outcome = awaitReply(fd: fd,
                                     deadline: sendTime.addingTimeInterval(timeout),
                                     sendTime: sendTime,
                                     ttl: ttl)
            switch outcome {
            case .hop(let hop, let reachedDestination):
                continuation.yield(hop)
                if reachedDestination || hop.ipAddress == destIP { return finish(continuation) }
            case .timeout:
                continuation.yield(Hop(ttl: ttl, ipAddress: nil))
            case .cancelled:
                return finish(continuation)
            }
        }
        finish(continuation)
    }

    private static func finish(_ continuation: AsyncStream<Hop>.Continuation) {
        continuation.finish()
    }

    // MARK: - Receiving

    private enum ReplyOutcome {
        case hop(Hop, reachedDestination: Bool)
        case timeout
        case cancelled
    }

    /// Waits (up to `deadline`) for an ICMP reply relevant to the current probe.
    private static func awaitReply(fd: Int32,
                                   deadline: Date,
                                   sendTime: Date,
                                   ttl: Int) -> ReplyOutcome {
        while true {
            if Task.isCancelled { return .cancelled }

            let remaining = deadline.timeIntervalSinceNow
            if remaining <= 0 { return .timeout }

            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let ready = poll(&pfd, 1, Int32(remaining * 1000))
            if ready <= 0 { return .timeout }

            var buffer = [UInt8](repeating: 0, count: 1500)
            var fromAddr = sockaddr_in()
            var fromLen = socklen_t(MemoryLayout<sockaddr_in>.size)
            let n = buffer.withUnsafeMutableBytes { rb -> Int in
                withUnsafeMutablePointer(to: &fromAddr) { fp in
                    fp.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                        recvfrom(fd, rb.baseAddress, rb.count, 0, sa, &fromLen)
                    }
                }
            }
            guard n > 0 else { return .timeout }

            let fallback = ipString(from: fromAddr.sin_addr)
            guard let reply = parseReply(buffer, length: n, fallbackSource: fallback) else {
                continue // Unrelated packet; keep waiting within the deadline.
            }

            let rtt = Date().timeIntervalSince(sendTime) * 1000
            switch reply.type {
            case 0: // Echo Reply — destination reached.
                return .hop(Hop(ttl: ttl, ipAddress: reply.sourceIP, rttMillis: rtt),
                            reachedDestination: true)
            case 11: // Time Exceeded — intermediate router.
                return .hop(Hop(ttl: ttl, ipAddress: reply.sourceIP, rttMillis: rtt),
                            reachedDestination: false)
            case 3: // Destination Unreachable — responder is on-path; report it.
                return .hop(Hop(ttl: ttl, ipAddress: reply.sourceIP, rttMillis: rtt),
                            reachedDestination: false)
            default:
                continue
            }
        }
    }

    // MARK: - Parsing

    private struct ICMPReply {
        let type: UInt8
        let code: UInt8
        let sourceIP: String?
    }

    /// Parses a received datagram. On Darwin, ICMP datagram-socket reads include
    /// the IPv4 header, so we detect and skip it when present.
    private static func parseReply(_ buf: [UInt8], length: Int, fallbackSource: String?) -> ICMPReply? {
        guard length > 0 else { return nil }
        var offset = 0
        var source = fallbackSource

        if (buf[0] >> 4) == 4 {
            let ihl = Int(buf[0] & 0x0F) * 4
            if ihl >= 20, length >= ihl + 2 {
                offset = ihl
                source = "\(buf[12]).\(buf[13]).\(buf[14]).\(buf[15])"
            }
        }

        guard length >= offset + 2 else { return nil }
        return ICMPReply(type: buf[offset], code: buf[offset + 1], sourceIP: source)
    }

    // MARK: - Packet construction

    private static func makeEchoRequest(identifier: UInt16, sequence: UInt16) -> [UInt8] {
        var packet: [UInt8] = [
            8, 0,               // type (Echo Request), code
            0, 0,               // checksum placeholder
            UInt8(identifier >> 8), UInt8(identifier & 0xFF),
            UInt8(sequence >> 8), UInt8(sequence & 0xFF),
        ]
        packet.append(contentsOf: Array("MapsProjectTrace".utf8))

        let sum = checksum(packet)
        packet[2] = UInt8(sum >> 8)
        packet[3] = UInt8(sum & 0xFF)
        return packet
    }

    /// Standard Internet checksum (one's-complement sum of 16-bit big-endian words).
    private static func checksum(_ data: [UInt8]) -> UInt16 {
        var sum: UInt32 = 0
        var i = 0
        while i + 1 < data.count {
            sum += (UInt32(data[i]) << 8) | UInt32(data[i + 1])
            i += 2
        }
        if i < data.count {
            sum += UInt32(data[i]) << 8
        }
        while (sum >> 16) != 0 {
            sum = (sum & 0xFFFF) + (sum >> 16)
        }
        return UInt16(~sum & 0xFFFF)
    }

    // MARK: - Address helpers

    private static func resolveIPv4(host: String) -> sockaddr_in? {
        var hints = addrinfo()
        hints.ai_family = AF_INET
        hints.ai_socktype = SOCK_DGRAM

        var result: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &result) == 0, let info = result else {
            return nil
        }
        defer { freeaddrinfo(result) }

        guard let addrPtr = info.pointee.ai_addr else { return nil }
        var addr = sockaddr_in()
        memcpy(&addr, addrPtr, MemoryLayout<sockaddr_in>.size)
        return addr
    }

    private static func ipString(from addr: in_addr) -> String {
        var mutable = addr
        var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        inet_ntop(AF_INET, &mutable, &buffer, socklen_t(INET_ADDRSTRLEN))
        return String(cString: buffer)
    }
}
