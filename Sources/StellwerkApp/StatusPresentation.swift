import StellwerkCore
import SwiftUI

/// Label, colour and dot shape of a session status, after the status markers of the design canvas.
struct StatusPresentation {
    enum DotStyle {
        case filled
        case halo
        case ring
        case square
    }

    let label: String
    let detail: String?
    let color: Color
    let dot: DotStyle

    init(status: SessionStatus, now: Date) {
        let category = StatusCategory(status)
        color = Self.color(category)
        dot = Self.dot(category)
        switch status {
        case .running:
            label = L10n.string("status.running")
            detail = nil
        case let .waiting(reason):
            label = Self.waitingLabel(reason)
            detail = nil
        case .done:
            label = L10n.string("status.done")
            detail = nil
        case .paused:
            label = L10n.string("status.paused")
            detail = nil
        case let .error(failure):
            label = Self.failureLabel(failure)
            detail = Self.failureDetail(failure)
        case let .limit(resetsAt):
            label = resetsAt.map {
                L10n.format(
                    "status.limit.until",
                    HeaderMetrics.resetTime($0, now: now, locale: .current, timeZone: .current)
                )
            } ?? L10n.string("status.limit")
            detail = nil
        }
    }

    static func color(_ category: StatusCategory) -> Color {
        switch category {
        case .waiting, .limit: Theme.waiting
        case .error: Theme.error
        case .running: Theme.accent
        case .done: Theme.done
        case .paused: Theme.secondaryText
        }
    }

    static func dot(_ category: StatusCategory) -> DotStyle {
        switch category {
        case .waiting: .halo
        case .error: .square
        case .limit, .running: .filled
        case .done, .paused: .ring
        }
    }

    /// One word for rows, tabs and section titles.
    static func shortLabel(_ category: StatusCategory) -> String {
        switch category {
        case .waiting: L10n.string("status.short.waiting")
        case .error: L10n.string("status.short.error")
        case .limit: L10n.string("status.limit")
        case .running: L10n.string("status.running")
        case .done: L10n.string("status.done")
        case .paused: L10n.string("status.paused")
        }
    }

    /// "42 min", "1 h 5 min", "2 d 3 h": for "since" and the time in a status.
    static func duration(from start: Date, to end: Date) -> String {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .abbreviated
        formatter.allowedUnits = [.day, .hour, .minute]
        formatter.maximumUnitCount = 2
        formatter.zeroFormattingBehavior = .dropLeading
        return formatter.string(from: max(end.timeIntervalSince(start), 0)) ?? ""
    }

    /// "3 waiting", "1 error", ...
    static func count(_ count: Int, of category: StatusCategory) -> String {
        switch category {
        case .waiting: L10n.plural("count.waiting", count)
        case .error: L10n.plural("count.error", count)
        case .limit: L10n.plural("count.limit", count)
        case .running: L10n.plural("count.running", count)
        case .done: L10n.plural("count.done", count)
        case .paused: L10n.plural("count.paused", count)
        }
    }

    /// The last thing a session did: `Tool(summary)`, the wait with its command or question, the error with its
    /// text, or the first line of Claude's last answer.
    static func activityText(_ activity: SessionActivity) -> String {
        switch activity {
        case let .tool(name, summary?):
            "\(name)(\(summary))"
        case let .tool(name, nil):
            name
        case let .waiting(reason, summary?):
            L10n.format("activity.withDetail", waitingLabel(reason), summary)
        case let .waiting(reason, nil):
            waitingLabel(reason)
        case let .failure(failure, text?):
            L10n.format("activity.withDetail", failureLabel(failure), text)
        case let .failure(failure, nil):
            failureLabel(failure)
        case let .answer(text):
            text
        }
    }

    private static func waitingLabel(_ reason: WaitReason) -> String {
        switch reason {
        case let .permission(tool?): L10n.format("status.waiting.permissionTool", tool)
        case .permission(nil): L10n.string("status.waiting.permission")
        case .question: L10n.string("status.waiting.question")
        case .elicitation: L10n.string("status.waiting.elicitation")
        }
    }

    private static func failureLabel(_ failure: SessionFailure) -> String {
        switch failure {
        case let .stopFailure(reason, _):
            switch reason {
            case .authenticationFailed: L10n.string("status.error.authentication")
            case .billingError: L10n.string("status.error.billing")
            case .serverError: L10n.string("status.error.server")
            case .rateLimit: L10n.string("status.limit")
            case let .other(raw): L10n.format("status.error.other", raw)
            }
        case let .exited(code): L10n.format("status.error.exited", Int(code))
        case let .signaled(signal?): L10n.format("status.error.signal", Int(signal))
        case .signaled(nil): L10n.string("status.error.signaled")
        }
    }

    private static func failureDetail(_ failure: SessionFailure) -> String? {
        if case let .stopFailure(_, details) = failure {
            return details
        }
        return nil
    }
}
