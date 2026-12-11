import Foundation
import StellwerkCore
import SwiftUI

extension View {
    /// A tooltip only when there is text, so an empty one does not cover the surrounding help.
    @ViewBuilder
    func optionalHelp(_ text: String?) -> some View {
        if let text {
            help(text)
        } else {
            self
        }
    }

    @ViewBuilder
    func optionalAccessibilityHint(_ text: String?) -> some View {
        if let text {
            accessibilityHint(text)
        } else {
            self
        }
    }
}

/// The tooltip of a session's token figure: the split by main conversation and subagents, by kind, and the
/// status line's context fill.
enum UsagePresentation {
    static func tooltip(usage: ConversationUsage?, contextUsedPercentage: Double?, locale: Locale = .current) -> String? {
        var lines: [String] = []
        if let usage {
            let tokens = { (count: Int) in MetricsFormat.tokens(count, locale: locale) }
            let combined = usage.combined
            lines.append(L10n.format("usage.main", tokens(usage.main.total)))
            lines.append(L10n.format("usage.subagents", String(usage.subagentCount), tokens(usage.subagents.total)))
            lines.append(L10n.format("usage.input", tokens(combined.input)))
            lines.append(L10n.format("usage.output", tokens(combined.output)))
            lines.append(L10n.format("usage.cacheWrite", tokens(combined.cacheWrite)))
            lines.append(L10n.format("usage.cacheRead", tokens(combined.cacheRead)))
        }
        if let contextUsedPercentage, contextUsedPercentage > 0 {
            lines.append(L10n.format("usage.context", MetricsFormat.percent(contextUsedPercentage, locale: locale)))
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }
}
