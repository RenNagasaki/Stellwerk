import Foundation

/// Reordering of the open sessions. One order serves the tab bar, the sidebar and the restore offer.
public enum SessionOrder {
    public enum Placement: Equatable, Sendable {
        case before(String)
        case after(String)
    }

    /// A tab dropped on another tab takes its place: a tab from the left lands after the target, any other
    /// (from the right or from outside the bar) before it.
    public static func placement(dropping token: String, onto target: String, bar: [String]) -> Placement {
        if let from = bar.firstIndex(of: token), let to = bar.firstIndex(of: target), from < to {
            return .after(target)
        }
        return .before(target)
    }

    /// Moves `token` next to the anchor. Nil when nothing changes: unknown token or anchor, or the anchor is
    /// the token itself.
    public static func moving(_ token: String, to placement: Placement, in order: [String]) -> [String]? {
        let anchor: String
        switch placement {
        case let .before(target), let .after(target): anchor = target
        }
        guard token != anchor, order.contains(token), order.contains(anchor) else { return nil }
        var result = order.filter { $0 != token }
        guard let index = result.firstIndex(of: anchor) else { return nil }
        if case .after = placement {
            result.insert(token, at: index + 1)
        } else {
            result.insert(token, at: index)
        }
        return result == order ? nil : result
    }
}
