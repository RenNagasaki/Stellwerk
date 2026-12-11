import Darwin
import Foundation

public enum BridgeSocketError: Error, Equatable, Sendable {
    /// `sockaddr_un.sun_path` holds 104 bytes including the terminating NUL.
    case pathTooLong(path: String, bytes: Int, limit: Int)
    case system(call: String, errno: Int32)
    case timedOut
}

enum SocketSupport {
    static var maxPathBytes: Int { MemoryLayout.size(ofValue: sockaddr_un().sun_path) - 1 }

    static func address(for path: String) throws -> sockaddr_un {
        let bytes = Array(path.utf8)
        guard bytes.count <= maxPathBytes else {
            throw BridgeSocketError.pathTooLong(path: path, bytes: bytes.count, limit: maxPathBytes)
        }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            buffer.copyBytes(from: bytes)
            buffer[bytes.count] = 0
        }
        return address
    }

    static func withSockaddr<T>(_ address: sockaddr_un, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T {
        var copy = address
        return withUnsafePointer(to: &copy) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
    }

    static func makeSocket() throws -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw BridgeSocketError.system(call: "socket", errno: errno) }
        var on: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        do {
            try setNonBlocking(fd)
        } catch {
            close(fd)
            throw error
        }
        return fd
    }

    static func setNonBlocking(_ fd: Int32) throws {
        let flags = fcntl(fd, F_GETFL)
        guard flags >= 0, fcntl(fd, F_SETFL, flags | O_NONBLOCK) == 0 else {
            throw BridgeSocketError.system(call: "fcntl", errno: errno)
        }
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
    }

    static func now() -> UInt64 { clock_gettime_nsec_np(CLOCK_UPTIME_RAW) }

    static func deadline(after duration: Duration) -> UInt64 {
        let (seconds, attoseconds) = duration.components
        let nanoseconds = max(0, seconds) * 1_000_000_000 + max(0, attoseconds) / 1_000_000_000
        return now() + UInt64(nanoseconds)
    }

    /// Waits until `fd` is ready for `events` or the deadline passes; false on timeout.
    static func wait(_ fd: Int32, for events: Int16, until deadline: UInt64) throws -> Bool {
        while true {
            let current = now()
            guard current < deadline else { return false }
            let milliseconds = Int32(min(UInt64(Int32.max), (deadline - current + 999_999) / 1_000_000))
            var descriptor = pollfd(fd: fd, events: events, revents: 0)
            let result = poll(&descriptor, 1, milliseconds)
            if result > 0 { return true }
            if result < 0 && errno != EINTR { throw BridgeSocketError.system(call: "poll", errno: errno) }
        }
    }

    static func writeAll(_ fd: Int32, _ data: Data, until deadline: UInt64) throws {
        try data.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
            var offset = 0
            while offset < buffer.count {
                let written = write(fd, buffer.baseAddress! + offset, buffer.count - offset)
                if written > 0 {
                    offset += written
                } else if written < 0 && (errno == EAGAIN || errno == EINTR) {
                    guard try wait(fd, for: Int16(POLLOUT), until: deadline) else { throw BridgeSocketError.timedOut }
                } else {
                    throw BridgeSocketError.system(call: "write", errno: errno)
                }
            }
        }
    }

    /// Reads until EOF. Nil when the peer sends more than `limit` bytes or the deadline passes first.
    static func readToEnd(_ fd: Int32, limit: Int, until deadline: UInt64) -> Data? {
        var data = Data()
        var chunk = [UInt8](repeating: 0, count: 16 * 1024)
        while true {
            let count = chunk.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
            if count > 0 {
                data.append(contentsOf: chunk[0..<count])
                if data.count > limit { return nil }
            } else if count == 0 {
                return data
            } else if errno == EAGAIN || errno == EINTR {
                guard (try? wait(fd, for: Int16(POLLIN), until: deadline)) == true else { return nil }
            } else {
                return data
            }
        }
    }
}
