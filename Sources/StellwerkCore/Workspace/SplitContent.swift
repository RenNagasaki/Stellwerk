import Foundation

/// A column added by drag or "Open as column beside". `after` nil means first position.
public struct AddedColumn: Equatable, Sendable {
    public let token: String
    public var after: String?

    public init(token: String, after: String?) {
        self.token = token
        self.after = after
    }
}

/// The in-memory changes to the active layout's content. Reset when another layout is picked.
public struct SplitColumns: Equatable, Sendable {
    public private(set) var added: [AddedColumn]
    public private(set) var closed: Set<String>

    public init(added: [AddedColumn] = [], closed: Set<String> = []) {
        self.added = added
        self.closed = closed
    }

    /// Re-adding a session moves it; a closed session reopens.
    public mutating func add(_ token: String, after anchor: String?) {
        guard token != anchor else { return }
        unlink(token)
        closed.remove(token)
        added.append(AddedColumn(token: token, after: anchor))
    }

    public mutating func close(_ token: String) {
        unlink(token)
        closed.insert(token)
    }

    /// Forgets the session entirely, as when it is removed from the app. Columns anchored on a pane of the
    /// layout's rule move their anchor to the pane before it in `shown` (resolved with `keepClosed`).
    public mutating func remove(_ token: String, shown: [String] = []) {
        let isAdded = added.contains { $0.token == token }
        unlink(token)
        closed.remove(token)
        guard !isAdded, let index = shown.firstIndex(of: token) else { return }
        let before = index > 0 ? shown[index - 1] : nil
        for i in added.indices where added[i].after == token {
            added[i].after = before
        }
    }

    /// Columns anchored on the token keep their place by taking over its anchor.
    private mutating func unlink(_ token: String) {
        guard let index = added.firstIndex(where: { $0.token == token }) else { return }
        let anchor = added[index].after
        added.remove(at: index)
        for i in added.indices where added[i].after == token {
            added[i].after = anchor
        }
    }
}

public enum SplitContent {
    /// Tokens of the side-by-side panes in order: the layout's rule over `summaries` (start order), minus
    /// closed columns, with added columns at their anchors. `sticky` keeps the focused pane in waiting only.
    /// `keepClosed` keeps closed panes in place: the order `SplitColumns.remove` re-anchors against.
    /// Group, Ungrouped and Independent sources follow `SessionBucket`.
    public static func resolve(
        layout: SavedLayout,
        summaries: [SessionSummary],
        membership: Membership,
        groups: [SessionGroup],
        columns: SplitColumns,
        sticky: String? = nil,
        keepClosed: Bool = false
    ) -> [String] {
        let known = Set(summaries.map(\.token))
        var tokens = summaries.filter { summary in
            let bucket = { SessionBucket.of(summary, membership: membership, groups: groups) }
            switch layout.source {
            case .allOpen:
                return true
            case .group(let id):
                return bucket() == .group(id)
            case .ungrouped:
                return bucket() == .ungrouped
            case .independent:
                return bucket() == .independent
            case .waitingOnly:
                if case .waiting = summary.status { return true }
                return summary.token == sticky
            }
        }.map(\.token)
        // Closed panes are dropped only after the added columns are placed, so they still serve as anchors.
        for column in columns.added where known.contains(column.token) && !columns.closed.contains(column.token) {
            tokens.removeAll { $0 == column.token }
            if let anchor = column.after {
                let index = tokens.firstIndex(of: anchor).map { $0 + 1 } ?? tokens.endIndex
                tokens.insert(column.token, at: index)
            } else {
                tokens.insert(column.token, at: 0)
            }
        }
        if !keepClosed {
            tokens.removeAll { columns.closed.contains($0) }
        }
        return tokens
    }

    /// Splits the panes into pages of `columns x rows`, never more than 12 per page.
    public static func pages(_ tokens: [String], columns: Int, rows: Int) -> [[String]] {
        let perPage = min(max(columns, 1) * max(rows, 1), SavedLayout.maxPanesPerPage)
        return stride(from: 0, to: tokens.count, by: perPage).map {
            Array(tokens[$0..<min($0 + perPage, tokens.count)])
        }
    }

    public static func pageIndex(of token: String, in tokens: [String], columns: Int, rows: Int) -> Int? {
        pages(tokens, columns: columns, rows: rows).firstIndex { $0.contains(token) }
    }
}
