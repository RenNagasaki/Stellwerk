import Foundation

/// One tracker per launch token; messages for a token that was never registered (or already removed) are dropped.
public struct SessionRouter: Equatable, Sendable {
    public private(set) var trackers: [String: SessionStatusTracker] = [:]

    public init() {}

    public subscript(token: String) -> SessionStatusTracker? {
        trackers[token]
    }

    public mutating func register(
        token: String, resumedSessionID: String? = nil, now: Date = Date(), dormant: DormantStatus? = nil
    ) {
        guard trackers[token] == nil else { return }
        trackers[token] = if let dormant {
            SessionStatusTracker(launchToken: token, resumedSessionID: resumedSessionID, now: now, dormant: dormant)
        } else {
            SessionStatusTracker(launchToken: token, resumedSessionID: resumedSessionID, now: now)
        }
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

    public mutating func cancelPause(token: String) {
        trackers[token]?.cancelPause()
    }

    public mutating func pauseTerminationSent(token: String) {
        trackers[token]?.pauseTerminationSent()
    }

    public mutating func requestRelaunch(token: String) {
        trackers[token]?.requestRelaunch()
    }

    public mutating func requestStop(token: String) {
        trackers[token]?.requestStop()
    }

    public mutating func processExited(token: String, _ exit: ProcessExit, now: Date = Date()) {
        trackers[token]?.processExited(exit, now: now)
    }
}
