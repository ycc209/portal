import Darwin
import Foundation

/// All sockets have a single owner. Shutdown interrupts the workers, close happens on last release.
final class Channel: @unchecked Sendable {
    let fd: Int32
    let ip: String
    init(_ fd: Int32, _ ip: String) {
        self.fd = fd; self.ip = ip
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        var on: Int32 = 1, timeout = timeval(tv_sec: 6, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, 4)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    }
    deinit { Darwin.close(fd) }
    func stop() { shutdown(fd, SHUT_RDWR) }

    static func interface(_ ip: String) -> UInt32? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return nil }
        defer { freeifaddrs(list) }
        var cursor = list
        while let item = cursor?.pointee {
            cursor = item.ifa_next
            guard let addr = item.ifa_addr, addr.pointee.sa_family == AF_INET,
                  String(cString: item.ifa_name).hasPrefix("utun") else { continue }
            let value = addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr }
            if value == inet_addr(ip) { return if_nametoindex(item.ifa_name) }
        }
        return nil
    }

    static func make(_ ip: String, _ port: Int, via index: UInt32? = nil, listen: Bool = false) -> Channel? {
        guard let port = UInt16(exactly: port), index != nil || ["127.0.0.1", "::1"].contains(ip) else { return nil }
        let v6 = ip == "::1"
        let fd = socket(v6 ? AF_INET6 : AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        let channel = Channel(fd, ip)
        if var index {
            guard index != 0, setsockopt(fd, IPPROTO_IP, IP_BOUND_IF, &index, 4) == 0 else { return nil }
        }
        guard fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else { return nil }
        func configure<T>(_ addr: inout T) -> Int32 {
            withUnsafePointer(to: &addr) { raw in
                raw.withMemoryRebound(to: sockaddr.self, capacity: 1) { ptr in
                    let size = socklen_t(MemoryLayout<T>.size)
                    if listen {
                        var one: Int32 = 1
                        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, 4)
                        return bind(fd, ptr, size)
                    }
                    return Darwin.connect(fd, ptr, size)
                }
            }
        }
        let status: Int32
        if v6 {
            var addr = sockaddr_in6()
            addr.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
            addr.sin6_family = sa_family_t(AF_INET6); addr.sin6_port = port.bigEndian
            addr.sin6_addr = in6addr_loopback
            status = configure(&addr)
        } else {
            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET); addr.sin_port = port.bigEndian
            guard inet_pton(AF_INET, ip, &addr.sin_addr) == 1 else { return nil }
            status = configure(&addr)
        }
        if listen { return status == 0 && Darwin.listen(fd, 32) == 0 ? channel : nil }
        if status != 0 {
            guard errno == EINPROGRESS else { return nil }
            var item = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
            var err: Int32 = 0, len: socklen_t = 4
            guard poll(&item, 1, 4000) == 1, getsockopt(fd, SOL_SOCKET, SO_ERROR, &err, &len) == 0, err == 0 else { return nil }
        }
        guard fcntl(fd, F_SETFL, 0) == 0 else { return nil }
        return channel
    }

    var port: Int {
        var addr = sockaddr_in(), len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let rc = withUnsafeMutablePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &len) }
        }
        return rc == 0 ? Int(UInt16(bigEndian: addr.sin_port)) : 0
    }

    func acceptOne() -> Channel? {
        var addr = sockaddr_in(), len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let socket = withUnsafeMutablePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { accept(fd, $0, &len) }
        }
        guard socket >= 0 else { return nil }
        _ = fcntl(socket, F_SETFL, 0)
        var buf = [CChar](repeating: 0, count: 16)
        inet_ntop(AF_INET, &addr.sin_addr, &buf, socklen_t(buf.count))
        return Channel(socket, String(decoding: buf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self))
    }

    private func sendAll(_ bytes: UnsafeRawPointer, _ size: Int) -> Bool {
        var pos = 0
        while pos < size {
            let n = send(fd, bytes + pos, size - pos, 0)
            guard n > 0 else { return false }
            pos += n
        }
        return true
    }

    func write(_ data: Data) -> Bool {
        guard !data.isEmpty && data.count <= 1_048_576 else { return false }
        var count = UInt32(data.count).bigEndian
        return sendAll(&count, 4) && data.withUnsafeBytes { sendAll($0.baseAddress!, data.count) }
    }

    func read(maximum: Int = 1_048_576) -> Data? {
        var word: UInt32 = 0
        guard recv(fd, &word, 4, MSG_WAITALL) == 4 else { return nil }
        let size = Int(UInt32(bigEndian: word))
        guard size > 0 && size <= maximum else { return nil }
        var data = Data(count: size)
        let n = data.withUnsafeMutableBytes { recv(fd, $0.baseAddress!, size, MSG_WAITALL) }
        return n == size ? data : nil
    }

    func waitForMessage() -> Bool {
        var item = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        return poll(&item, 1, 65_000) == 1 && usable()
    }

    func usable() -> Bool {
        var byte: UInt8 = 0
        let n = recv(fd, &byte, 1, MSG_PEEK | MSG_DONTWAIT)
        return n > 0 || (n < 0 && errno == EAGAIN)
    }

    func relay(_ other: Channel) {
        defer { stop(); other.stop() }
        var items = [pollfd(fd: fd, events: Int16(POLLIN), revents: 0), pollfd(fd: other.fd, events: Int16(POLLIN), revents: 0)]
        var bytes = [UInt8](repeating: 0, count: 32768)
        while poll(&items, 2, 300_000) > 0 {
            for i in 0..<2 where items[i].revents != 0 {
                let count = recv(items[i].fd, &bytes, bytes.count, 0)
                guard count > 0, (i == 0 ? other : self).sendAll(bytes, count) else { return }
            }
        }
    }
}

@MainActor final class Gate {
    let socket: Channel
    private let source: DispatchSourceRead
    init(_ channel: Channel, handle: @escaping @MainActor (Channel) async -> Void) {
        socket = channel
        source = DispatchSource.makeReadSource(fileDescriptor: channel.fd, queue: .main)
        source.setEventHandler {
            guard let next = channel.acceptOne() else { return }
            Task { @MainActor in await handle(next) }
        }
        source.setCancelHandler { _ = channel }
        source.resume()
    }
    func stop() { source.cancel(); socket.stop() }
}

func blocking<T: Sendable>(_ action: @escaping @Sendable () -> T) async -> T {
    await withCheckedContinuation { continuation in
        DispatchQueue.global(qos: .utility).async { continuation.resume(returning: action()) }
    }
}
