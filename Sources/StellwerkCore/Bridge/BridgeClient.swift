import Darwin
import Foundation

public enum BridgeSendResult: Equatable, Sendable {
    case sent
    case failed(BridgeSocketError)
}

/// Sends one bridge message per connection, never blocking past the budget.
public enum BridgeClient {
    public static let defaultBudget: Duration = .seconds(1)

    public static func send(
        _ message: BridgeMessage,
        to socketPath: String,
        budget: Duration = defaultBudget
    ) -> BridgeSendResult {
        sendRaw(message.encoded(), to: socketPath, budget: budget)
    }

    static func sendRaw(_ bytes: Data, to socketPath: String, budget: Duration) -> BridgeSendResult {
        let deadline = SocketSupport.deadline(after: budget)
        do {
            let address = try SocketSupport.address(for: socketPath)
            let fd = try SocketSupport.makeSocket()
            defer { close(fd) }
            try connect(fd, to: address, until: deadline)
            try SocketSupport.writeAll(fd, bytes, until: deadline)
            shutdown(fd, SHUT_WR)
            return .sent
        } catch let error as BridgeSocketError {
            return .failed(error)
        } catch {
            return .failed(.system(call: "send", errno: 0))
        }
    }

    private static func connect(_ fd: Int32, to address: sockaddr_un, until deadline: UInt64) throws {
        let result = SocketSupport.withSockaddr(address) { Darwin.connect(fd, $0, $1) }
        if result == 0 { return }
        guard errno == EINPROGRESS || errno == EINTR else {
            throw BridgeSocketError.system(call: "connect", errno: errno)
        }
        guard try SocketSupport.wait(fd, for: Int16(POLLOUT), until: deadline) else { throw BridgeSocketError.timedOut }
        var socketError: Int32 = 0
        var length = socklen_t(MemoryLayout<Int32>.size)
        guard getsockopt(fd, SOL_SOCKET, SO_ERROR, &socketError, &length) == 0 else {
            throw BridgeSocketError.system(call: "getsockopt", errno: errno)
        }
        guard socketError == 0 else { throw BridgeSocketError.system(call: "connect", errno: socketError) }
    }
}
