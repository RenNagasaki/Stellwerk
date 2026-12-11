import Foundation

public struct LimitCandidate: Equatable, Sendable {
    /// The session token.
    public let token: String
    public let status: SessionStatus
    public let processRunning: Bool
    /// The limit cut a turn short; an idle session flipped to `limit` is never resumed automatically.
    public let interrupted: Bool
    public let pausePending: Bool
    public let reset: Date?
    public let optedOut: Bool
    /// The reset a previous automatic resume was made for; one automatic resume per reset.
    public let lastAutoResumeReset: Date?
    /// A restored row without a process; its first launch continues the interrupted turn.
    public let dormant: Bool

    public init(
        token: String,
        status: SessionStatus,
        processRunning: Bool,
        interrupted: Bool,
        pausePending: Bool,
        reset: Date?,
        optedOut: Bool,
        lastAutoResumeReset: Date?,
        dormant: Bool = false
    ) {
        self.token = token
        self.status = status
        self.processRunning = processRunning
        self.interrupted = interrupted
        self.pausePending = pausePending
        self.reset = reset
        self.optedOut = optedOut
        self.lastAutoResumeReset = lastAutoResumeReset
        self.dormant = dormant
    }
}

public struct LimitResumePlan: Equatable, Sendable {
    /// Session tokens to resume now, in input order.
    public let due: [String]
    /// Resume time of every qualifying session, due ones included.
    public let scheduled: [String: Date]

    public init(due: [String], scheduled: [String: Date]) {
        self.due = due
        self.scheduled = scheduled
    }
}

public enum LimitResumePlanner {
    public static let grace: TimeInterval = 60

    /// Compares wall time on purpose: Claude Code reports `resets_at` as wall time.
    public static func evaluate(sessions: [LimitCandidate], autoResume: Bool, now: Date) -> LimitResumePlan {
        guard autoResume else { return LimitResumePlan(due: [], scheduled: [:]) }
        var due: [String] = []
        var scheduled: [String: Date] = [:]
        for candidate in sessions {
            guard let resumeAt = resumeTime(of: candidate) else { continue }
            scheduled[candidate.token] = resumeAt
            if resumeAt <= now { due.append(candidate.token) }
        }
        return LimitResumePlan(due: due, scheduled: scheduled)
    }

    private static func resumeTime(of candidate: LimitCandidate) -> Date? {
        guard case .limit = candidate.status,
              candidate.processRunning || candidate.dormant,
              candidate.interrupted,
              !candidate.pausePending,
              !candidate.optedOut,
              let reset = candidate.reset,
              candidate.lastAutoResumeReset != reset
        else { return nil }
        return reset.addingTimeInterval(grace)
    }
}
