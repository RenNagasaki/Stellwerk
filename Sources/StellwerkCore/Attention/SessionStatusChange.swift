import Foundation

/// One status change of a session, as notifications, the badge and the limit planner see it.
public struct SessionStatusChange: Equatable, Sendable {
    /// The session token, not the launch token.
    public let token: String
    public let from: SessionStatus
    public let to: SessionStatus
    public let processRunning: Bool
    /// Set only for the change caused by the process exit.
    public let endedBy: EndCause?
    public let turnStartedAt: Date?
    public let at: Date
    /// The status went back to what it was before a subagent's dialog, which is no new end of a turn.
    public let endsSubagentWait: Bool

    public init(
        token: String,
        from: SessionStatus,
        to: SessionStatus,
        processRunning: Bool,
        endedBy: EndCause?,
        turnStartedAt: Date?,
        at: Date,
        endsSubagentWait: Bool = false
    ) {
        self.token = token
        self.from = from
        self.to = to
        self.processRunning = processRunning
        self.endedBy = endedBy
        self.turnStartedAt = turnStartedAt
        self.at = at
        self.endsSubagentWait = endsSubagentWait
    }
}
