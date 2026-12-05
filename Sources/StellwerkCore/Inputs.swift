import Foundation

/// Monotonic time taken by the bridge helper at process start (`CLOCK_UPTIME_RAW`), comparable across processes.
public struct Stamp: Comparable, Hashable, Sendable {
    public let nanoseconds: UInt64

    public init(nanoseconds: UInt64) {
        self.nanoseconds = nanoseconds
    }

    public static func < (lhs: Stamp, rhs: Stamp) -> Bool {
        lhs.nanoseconds < rhs.nanoseconds
    }
}

/// Session status as reported by `claude agents --json`.
public enum AgentStatus: Equatable, Sendable {
    case busy
    case waiting
    case idle
}

public enum TrackerInput: Equatable, Sendable {
    case hook(HookEvent, Stamp)
    case statusLine(StatusLineSnapshot, Stamp)
    case activity(AgentStatus)
}

/// A bridge message tagged with the launch token of the session that produced it.
public struct RoutedMessage: Equatable, Sendable {
    public let token: String
    public let input: TrackerInput

    public init(token: String, input: TrackerInput) {
        self.token = token
        self.input = input
    }
}
