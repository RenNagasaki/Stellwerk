import StellwerkCore
import SwiftUI

/// Label, colour and dot shape of a session status, after the status markers of the design canvas.
struct StatusPresentation {
    enum DotStyle {
        case filled
        case halo
        case ring
        case ringDot
        case square
    }

    let label: String
    let detail: String?
    let color: Color
    let dot: DotStyle

    /// The limit part of a label: the automatic resume when scheduled, else the reset while it lies ahead.
    enum LimitLabel: Equatable {
        case resumes(Date)
        case resets(Date)
        case plain
    }

    /// Times are shown in `timeZone` (the app model's zone).
    init(summary: SessionSummary, now: Date, timeZone: TimeZone, locale: Locale = .current) {
        let status = summary.status
        let category = StatusCategory(status)
        color = Self.color(category)
        dot = Self.dot(category)
        let base: String
        switch status {
        case .running:
            base = L10n.string("status.running")
            detail = nil
        case let .waiting(reason):
            base = Self.waitingLabel(reason)
            detail = nil
        case .done:
            base = L10n.string("status.done")
            detail = nil
        case .ended:
            base = L10n.string("status.ended")
            detail = nil
        case .paused:
            base = L10n.string("status.paused")
            detail = nil
        case let .error(failure):
            base = Self.failureLabel(failure)
            detail = Self.failureDetail(failure)
        case .limit:
            switch Self.limitLabel(summary, now: now) {
            case let .resumes(date)?:
                base = L10n.format("status.limit.resumes", Self.time(date, now: now, timeZone: timeZone, locale: locale))
            case let .resets(date)?:
                base = L10n.format("status.limit.resets", Self.time(date, now: now, timeZone: timeZone, locale: locale))
            case .plain?, nil:
                base = L10n.string("status.limit")
            }
            detail = nil
        }
        label = summary.pausePending && (category == .running || category == .waiting)
            ? L10n.format("status.pausing", base)
            : base
    }

    /// nil for any status but `limit`.
    static func limitLabel(_ summary: SessionSummary, now: Date) -> LimitLabel? {
        guard case .limit = summary.status else { return nil }
        if let resumeAt = summary.autoResumeAt { return .resumes(resumeAt) }
        if let reset = summary.limitReset, reset > now { return .resets(reset) }
        return .plain
    }

    /// The short time today ("14:05", "2:05 PM"), else weekday and time.
    static func time(_ date: Date, now: Date, timeZone: TimeZone, locale: Locale = .current) -> String {
        MetricsFormat.resetTime(date, now: now, locale: locale, timeZone: timeZone)
    }

    static func color(_ category: StatusCategory) -> Color {
        switch category {
        case .waiting, .limit: Theme.waiting
        case .error: Theme.error
        case .running: Theme.accent
        case .done: Theme.done
        case .ended: Theme.ended
        case .paused: Theme.secondaryText
        }
    }

    static func dot(_ category: StatusCategory) -> DotStyle {
        switch category {
        case .waiting: .halo
        case .error: .square
        case .limit, .running: .filled
        case .done, .paused: .ring
        case .ended: .ringDot
        }
    }

    /// One word for rows and cards; a pending pause reads "Pausing" while the turn still runs.
    static func shortLabel(_ summary: SessionSummary) -> String {
        let category = StatusCategory(summary.status)
        if summary.pausePending, category == .running || category == .waiting {
            return L10n.string("status.short.pausing")
        }
        return shortLabel(category)
    }

    /// One word for rows, tabs and section titles.
    static func shortLabel(_ category: StatusCategory) -> String {
        switch category {
        case .waiting: L10n.string("status.short.waiting")
        case .error: L10n.string("status.short.error")
        case .limit: L10n.string("status.limit")
        case .running: L10n.string("status.running")
        case .done: L10n.string("status.done")
        case .ended: L10n.string("status.ended")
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
        case .ended: L10n.plural("count.ended", count)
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

    /// What a waiting session waits for, with its command or question when known; nil when it does not wait.
    static func waitReason(_ summary: SessionSummary) -> String? {
        guard case let .waiting(reason) = summary.status else { return nil }
        if let activity = summary.lastActivity, case .waiting = activity {
            return activityText(activity)
        }
        return waitingLabel(reason)
    }

    /// The failure text of a session in `error`; nil in any other status.
    static func failureText(_ summary: SessionSummary) -> String? {
        guard case let .error(failure) = summary.status else { return nil }
        if let activity = summary.lastActivity, case .failure = activity {
            return activityText(activity)
        }
        return failureDetail(failure).map { L10n.format("activity.withDetail", failureLabel(failure), $0) }
            ?? failureLabel(failure)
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
