import Foundation
import StellwerkCore

/// What VoiceOver reads for elements whose visible form carries meaning through colour, shape or bare numbers.
enum AccessibilityText {
    /// A sidebar row: "api, Waiting, shop, 1.2k tokens".
    static func sessionRow(
        _ summary: SessionSummary,
        projectLabel: String,
        tokens: Int?,
        hasConflict: Bool,
        locale: Locale = .current
    ) -> String {
        var parts = [summary.name, StatusPresentation.shortLabel(summary), projectLabel]
        if let tokens {
            parts.append(tokenCount(tokens, locale: locale))
        }
        if hasConflict {
            parts.append(L10n.string("conflict.mark"))
        }
        return parts.joined(separator: ", ")
    }

    /// "1.2k tokens".
    static func tokenCount(_ tokens: Int, locale: Locale = .current) -> String {
        L10n.plural("header.tokens", tokens, MetricsFormat.tokens(tokens, locale: locale))
    }

    /// The terminal host of a session: "api, terminal"; its value is the status label.
    static func terminal(name: String) -> String {
        L10n.format("accessibility.terminal", name)
    }

    /// "41 lines added, 17 lines deleted".
    static func changes(added: Int, deleted: Int) -> String {
        L10n.plural("accessibility.linesAdded", added) + ", " + L10n.plural("accessibility.linesDeleted", deleted)
    }

    /// A section header's value: "3 sessions, 1 waiting, 2 running". `sessions` is the header number, so it
    /// includes the `history` rows, which count as ended.
    static func section(sessions: Int, counts: StatusCounts, history: Int = 0) -> String {
        ([L10n.plural("overview.sessionCount", sessions)] + rowCounts(counts, history: history).map(\.text))
            .joined(separator: ", ")
    }

    /// The header's counts: open sessions per category, history rows added to Ended.
    static func rowCounts(_ counts: StatusCounts, history: Int) -> [(category: StatusCategory, text: String)] {
        StatusCategory.allCases.compactMap { category in
            let count = counts[category] + (category == .ended ? history : 0)
            return count > 0 ? (category, StatusPresentation.count(count, of: category)) : nil
        }
    }

    /// A sidebar history row: "api, Ended 14:05, shop"; `endedAt` from `HistoryPresentation.endedAt`.
    static func historyRow(name: String, endedAt: String, projectLabel: String) -> String {
        [name, endedAt, projectLabel].joined(separator: ", ")
    }
}
