import Foundation

/// The last thing a session did, for the sidebar and the overview cards. Carries no UI text of its own:
/// summaries and texts come from Claude Code, the app localizes the reasons.
public enum SessionActivity: Equatable, Sendable {
    case tool(name: String, summary: String?)
    case waiting(WaitReason, summary: String?)
    /// First non-empty line of Claude's last answer.
    case answer(String)
    /// `text` is Claude Code's error detail or last message for a StopFailure, nil for exits and signals.
    case failure(SessionFailure, text: String?)
}
