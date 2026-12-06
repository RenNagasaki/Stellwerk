import Foundation

/// Turns one shared probe result into activity inputs, matched to sessions by the pid of their `claude` process.
public enum ActivityDispatch {
    /// Sessions without a pid or with a pid the probe did not report get no message.
    public static func messages(
        statuses: [Int32: AgentStatus],
        sessions: [(token: String, pid: Int32?)]
    ) -> [RoutedMessage] {
        sessions.compactMap { session in
            guard let pid = session.pid, let status = statuses[pid] else { return nil }
            return RoutedMessage(token: session.token, input: .activity(status))
        }
    }
}
