import Foundation

public enum WaitingList {
    /// Waiting sessions, longest wait first; sessions without a wait start go last, ties keep input order.
    public static func entries(_ summaries: [SessionSummary]) -> [SessionSummary] {
        let waiting = summaries.enumerated().compactMap { index, summary -> (index: Int, since: Date?, summary: SessionSummary)? in
            guard case .waiting = summary.status else { return nil }
            return (index, summary.waitingSince, summary)
        }
        return waiting.sorted { lhs, rhs in
            switch (lhs.since, rhs.since) {
            case let (l?, r?) where l != r: return l < r
            case (.some, nil): return true
            case (nil, .some): return false
            default: return lhs.index < rhs.index
            }
        }.map(\.summary)
    }
}
