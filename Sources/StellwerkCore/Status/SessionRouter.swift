import Foundation

/// One tracker per launch token; messages for a token that was never registered (or already removed) are dropped.
public struct SessionRouter: Equatable, Sendable {
    public private(set) var trackers: [String: SessionStatusTracker] = [:]

    public init() {}

    public subscript(token: String) -> SessionStatusTracker? {
        trackers[token]
    }

    public mutating func register(token: String) {
        guard trackers[token] == nil else { return }
        trackers[token] = SessionStatusTracker(launchToken: token)
    }

    public mutating func remove(token: String) {
        trackers[token] = nil
    }

    /// Returns false when the token is unknown and the message was dropped.
    @discardableResult
    public mutating func route(_ message: RoutedMessage, now: Date) -> Bool {
        guard trackers[message.token] != nil else { return false }
        trackers[message.token]?.apply(message.input, now: now)
        return true
    }

    public mutating func requestPause(token: String) {
        trackers[token]?.requestPause()
    }

    public mutating func processExited(token: String, _ exit: ProcessExit) {
        trackers[token]?.processExited(exit)
    }
}
