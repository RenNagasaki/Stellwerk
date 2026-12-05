import Darwin
import Foundation
import Synchronization

/// Listens on a Unix socket for bridge messages and delivers the decodable ones as `RoutedMessage`s.
/// Each connection carries one message; undecodable ones are dropped.
public final class BridgeServer: Sendable {
    public let socketPath: String
    public let messages: AsyncStream<RoutedMessage>

    private let listenFD: Int32
    private let wakeRead: Int32
    private let wakeWrite: Int32
    private let continuation: AsyncStream<RoutedMessage>.Continuation
    private let connectionTimeout: Duration
    private let stopped = Mutex(false)
    private let acceptLoopDone = DispatchSemaphore(value: 0)

    /// Removes a file already at `socketPath`, binds with mode 0600 and starts accepting.
    public init(socketPath: String, connectionTimeout: Duration = .seconds(2)) throws {
        let address = try SocketSupport.address(for: socketPath)
        let fd = try SocketSupport.makeSocket()
        unlink(socketPath)
        let bound = SocketSupport.withSockaddr(address) { bind(fd, $0, $1) }
        guard bound == 0 else {
            let code = errno
            close(fd)
            throw BridgeSocketError.system(call: "bind", errno: code)
        }
        guard chmod(socketPath, 0o600) == 0, listen(fd, 64) == 0 else {
            let code = errno
            close(fd)
            unlink(socketPath)
            throw BridgeSocketError.system(call: "listen", errno: code)
        }
        var pipeFDs: [Int32] = [0, 0]
        guard pipe(&pipeFDs) == 0 else {
            let code = errno
            close(fd)
            unlink(socketPath)
            throw BridgeSocketError.system(call: "pipe", errno: code)
        }
        _ = fcntl(pipeFDs[0], F_SETFD, FD_CLOEXEC)
        _ = fcntl(pipeFDs[1], F_SETFD, FD_CLOEXEC)

        self.socketPath = socketPath
        self.listenFD = fd
        self.wakeRead = pipeFDs[0]
        self.wakeWrite = pipeFDs[1]
        self.connectionTimeout = connectionTimeout
        (self.messages, self.continuation) = AsyncStream.makeStream(of: RoutedMessage.self)

        let thread = Thread { [self] in acceptLoop() }
        thread.name = "stellwerk.bridge.accept"
        thread.start()
    }

    /// Stops accepting, removes the socket file and finishes `messages`. Safe to call more than once.
    public func stop() {
        let alreadyStopped = stopped.withLock { value in
            defer { value = true }
            return value
        }
        guard !alreadyStopped else { return }
        var byte: UInt8 = 1
        _ = write(wakeWrite, &byte, 1)
        acceptLoopDone.wait()
        close(listenFD)
        close(wakeRead)
        close(wakeWrite)
        unlink(socketPath)
        continuation.finish()
    }

    private func acceptLoop() {
        defer { acceptLoopDone.signal() }
        while true {
            var descriptors = [
                pollfd(fd: listenFD, events: Int16(POLLIN), revents: 0),
                pollfd(fd: wakeRead, events: Int16(POLLIN), revents: 0),
            ]
            let result = poll(&descriptors, 2, -1)
            if result < 0 {
                if errno == EINTR { continue }
                return
            }
            if descriptors[1].revents != 0 { return }
            guard descriptors[0].revents & Int16(POLLIN) != 0 else { continue }
            let client = accept(listenFD, nil, nil)
            guard client >= 0 else { continue }
            DispatchQueue.global(qos: .utility).async { [self] in handle(client) }
        }
    }

    private func handle(_ client: Int32) {
        defer { close(client) }
        guard (try? SocketSupport.setNonBlocking(client)) != nil else { return }
        let deadline = SocketSupport.deadline(after: connectionTimeout)
        guard let data = SocketSupport.readToEnd(client, limit: BridgeMessage.maxEncodedSize, until: deadline),
              let message = try? BridgeMessage.decode(data),
              let routed = try? message.routed()
        else { return }
        continuation.yield(routed)
    }
}
