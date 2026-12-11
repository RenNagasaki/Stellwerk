import Foundation

public enum WaitReason: Equatable, Sendable {
    case permission(tool: String?)
    case question
    case elicitation
}

public enum SessionFailure: Equatable, Sendable {
    case stopFailure(StopFailureReason, details: String?)
    case exited(Int32)
    case signaled(Int32?)
}

public enum SessionStatus: Equatable, Sendable {
    case running
    case waiting(WaitReason)
    case done
    case ended
    case paused
    case error(SessionFailure)
    case limit(resetsAt: Date?)
}
