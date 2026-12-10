import Foundation

public enum NotificationKind: Equatable, Sendable {
    case waiting
    case done
    case error
}

/// Sound is not part of a delivery: the app applies `NotificationSettings.sound` to every one.
public enum NotificationCommand: Equatable, Sendable {
    case deliver(NotificationKind, token: String)
    case removeWaiting(token: String)
    case refreshLimit
}

public enum NotificationPolicy {
    /// Commands in the order removeWaiting, deliver, refreshLimit. Removal and limit refresh ignore `appActive`.
    public static func evaluate(
        change: SessionStatusChange,
        settings: NotificationSettings,
        appActive: Bool
    ) -> [NotificationCommand] {
        let from = StatusCategory(change.from)
        let to = StatusCategory(change.to)
        guard from != to else { return [] }

        var commands: [NotificationCommand] = []
        if from == .waiting {
            commands.append(.removeWaiting(token: change.token))
        }
        if let kind = deliveredKind(change: change, from: from, to: to),
           !appActive,
           isEnabled(kind, in: settings) {
            commands.append(.deliver(kind, token: change.token))
        }
        if from == .limit || to == .limit {
            commands.append(.refreshLimit)
        }
        return commands
    }

    private static func deliveredKind(
        change: SessionStatusChange,
        from: StatusCategory,
        to: StatusCategory
    ) -> NotificationKind? {
        switch to {
        case .waiting:
            return .waiting
        case .done where (from == .running || from == .waiting) && change.processRunning && !change.endsSubagentWait:
            return .done
        case .error where change.endedBy == nil || change.endedBy == .process:
            return .error
        default:
            return nil
        }
    }

    private static func isEnabled(_ kind: NotificationKind, in settings: NotificationSettings) -> Bool {
        switch kind {
        case .waiting: settings.waiting
        case .done: settings.done
        case .error: settings.error
        }
    }
}
