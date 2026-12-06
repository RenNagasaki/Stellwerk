import Foundation

public enum WorkspaceSelection {
    /// The session to select after `selected` is closed: the next in `order`, else the previous, else nil.
    /// When `selected` is not in `order` (hidden by the search), the first visible session.
    public static func afterClose(selected: String, order: [String]) -> String? {
        guard let index = order.firstIndex(of: selected) else { return order.first }
        if index + 1 < order.count { return order[index + 1] }
        if index > 0 { return order[index - 1] }
        return nil
    }

    /// Wraps around; from nil or a token outside `order` it starts at the first session.
    public static func next(from current: String?, in order: [String]) -> String? {
        guard !order.isEmpty else { return nil }
        guard let current, let index = order.firstIndex(of: current) else { return order.first }
        return order[(index + 1) % order.count]
    }

    /// Wraps around; from nil or a token outside `order` it starts at the last session.
    public static func previous(from current: String?, in order: [String]) -> String? {
        guard !order.isEmpty else { return nil }
        guard let current, let index = order.firstIndex(of: current) else { return order.last }
        return order[(index - 1 + order.count) % order.count]
    }

    /// A new session joins the selected session's group, else Ungrouped (nil).
    public static func groupForNewSession(selected: String?, membership: Membership) -> GroupID? {
        selected.flatMap { membership[$0] }
    }

    /// Purges every in-memory trace of a removed session.
    public static func removeSession(
        _ token: String,
        membership: inout Membership,
        userNames: inout [String: String],
        columns: inout SplitColumns,
        sticky: inout String?,
        shown: [String] = []
    ) {
        membership[token] = nil
        userNames[token] = nil
        columns.remove(token, shown: shown)
        if sticky == token { sticky = nil }
    }
}
