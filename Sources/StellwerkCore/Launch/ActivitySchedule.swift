import Foundation

/// How often the shared activity probe runs, from the statuses of the live sessions.
public enum ActivitySchedule {
    public static let activeInterval: Duration = .seconds(2)
    public static let doneInterval: Duration = .seconds(5)

    /// Nil when no live session has a status the probe could still change. `pausePending`: any live session
    /// waits for its turn to end before it pauses.
    public static func interval(for statuses: [SessionStatus], pausePending: Bool = false) -> Duration? {
        if pausePending || statuses.contains(where: isActive) { return activeInterval }
        if statuses.contains(.done) { return doneInterval }
        return nil
    }

    private static func isActive(_ status: SessionStatus) -> Bool {
        switch status {
        case .running, .waiting: true
        case .done, .ended, .paused, .error, .limit: false
        }
    }
}
