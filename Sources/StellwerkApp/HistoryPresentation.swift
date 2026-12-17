import Foundation
import StellwerkCore

/// The last line of a history row, decided by the record's outcome and last activity.
enum HistoryLastLine: Equatable {
    /// "✓ <answer line>", or only "✓" without an answer.
    case done(answer: String?)
    /// `Tool(summary)` of the cut turn.
    case stoppedDuring(String)
    case stopped
    /// The failure's own text when it has one, else its kind.
    case error(RecordedFailure?, text: String?)
    case limitAt(String)
    case limit
    case paused

    init(_ record: SessionRecord) {
        switch record.outcome {
        case .done:
            if case let .answer(text) = record.lastActivity {
                self = .done(answer: text)
            } else {
                self = .done(answer: nil)
            }
        case .stopped:
            self = Self.toolText(record.lastActivity).map(Self.stoppedDuring) ?? .stopped
        case .limit:
            self = Self.toolText(record.lastActivity).map(Self.limitAt) ?? .limit
        case .error:
            if case let .failure(failure, text) = record.lastActivity {
                self = .error(failure, text: text)
            } else {
                self = .error(nil, text: nil)
            }
        case .paused:
            self = .paused
        }
    }

    private static func toolText(_ activity: RecordedActivity?) -> String? {
        guard case let .tool(name, summary) = activity else { return nil }
        return StatusPresentation.activityText(.tool(name: name, summary: summary))
    }

    var text: String {
        switch self {
        case let .done(answer?): "\u{2713} \(answer)"
        case .done(nil): "\u{2713}"
        case let .stoppedDuring(tool): L10n.format("history.stoppedDuring", tool)
        case .stopped: L10n.string("history.stopped")
        case let .error(_, text?): text
        case let .error(.exitCode(code)?, nil): L10n.format("status.error.exited", Int(code))
        case let .error(.signal(signal?)?, nil): L10n.format("status.error.signal", Int(signal))
        case .error(.signal(nil)?, nil): L10n.string("status.error.signaled")
        case let .error(.stopFailure(raw)?, nil): L10n.format("status.error.other", raw)
        case .error(nil, nil): L10n.string("history.outcome.error")
        case let .limitAt(tool): L10n.format("history.limitAt", tool)
        case .limit: L10n.string("history.limitReached")
        case .paused: L10n.string("history.outcome.paused")
        }
    }
}

/// What a history row offers.
enum HistoryRowAction: Equatable {
    case resume
    case startNew
    case blocked(HistoryBlock)
}

/// Texts of history rows and sections.
enum HistoryPresentation {
    static func outcomeLabel(_ outcome: SessionOutcome) -> String {
        switch outcome {
        case .done: L10n.string("history.outcome.done")
        case .stopped: L10n.string("history.outcome.stopped")
        case .error: L10n.string("history.outcome.error")
        case .limit: L10n.string("history.outcome.limit")
        case .paused: L10n.string("history.outcome.paused")
        }
    }

    static func outcomeCategory(_ outcome: SessionOutcome) -> StatusCategory {
        switch outcome {
        case .done: .done
        case .stopped, .paused: .paused
        case .error: .error
        case .limit: .limit
        }
    }

    /// "Today", "Yesterday", "This week" (only for the first of the week's day sections) or the date.
    static func title(
        of section: HistorySection, isFirstOfWeek: Bool, timeZone: TimeZone, locale: Locale = .current
    ) -> String? {
        switch section.kind {
        case .today: L10n.string("history.today")
        case .yesterday: L10n.string("history.yesterday")
        case .thisWeek: isFirstOfWeek ? L10n.string("history.thisWeek") : nil
        case let .date(day): formatted(day, template: "yMMMEd", timeZone: timeZone, locale: locale)
        }
    }

    /// The time of day; in the week's sections with the weekday, as their header names no day.
    static func endTime(
        _ record: SessionRecord, in section: HistorySection, timeZone: TimeZone, locale: Locale = .current
    ) -> String {
        if case .thisWeek = section.kind {
            return formatted(record.endedAt, template: "EEEjmm", timeZone: timeZone, locale: locale)
        }
        return formatted(record.endedAt, template: "jmm", timeZone: timeZone, locale: locale)
    }

    /// Date and time of day, for the detail of a sidebar history row.
    static func dateTime(_ date: Date, timeZone: TimeZone, locale: Locale = .current) -> String {
        formatted(date, template: "yMMMdjmm", timeZone: timeZone, locale: locale)
    }

    /// "Ended 14:05" of a sidebar history row; the weekday is added outside today.
    static func endedAt(_ record: SessionRecord, now: Date, timeZone: TimeZone, locale: Locale = .current) -> String {
        L10n.format("sidebarHistory.endedAt", StatusPresentation.time(record.endedAt, now: now, timeZone: timeZone, locale: locale))
    }

    static func duration(_ record: SessionRecord) -> String {
        L10n.format("history.duration", StatusPresentation.duration(from: record.startedAt, to: record.endedAt))
    }

    /// The project's label among the history's projects; independent sessions have none.
    static func projectLabel(_ record: SessionRecord, labels: [String: String]) -> String {
        if record.isIndependent {
            return L10n.string("history.noProject")
        }
        return labels[record.folder] ?? URL(fileURLWithPath: record.folder).lastPathComponent
    }

    /// The group's current name; a group that no longer exists reads "No group".
    static func groupLabel(_ record: SessionRecord, groups: [SessionGroup]) -> String {
        if record.isIndependent {
            return L10n.string("section.independent")
        }
        return groups.first { $0.id == record.groupID }?.name ?? L10n.string("history.noGroup")
    }

    static func blockText(_ block: HistoryBlock) -> String {
        switch block {
        case .folderMissing: L10n.string("history.folderMissing")
        case let .runningElsewhere(pid): L10n.format("history.runningElsewhere", Int(pid))
        }
    }

    private static func formatted(_ date: Date, template: String, timeZone: TimeZone, locale: Locale) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter.string(from: date)
    }
}
