import Foundation

/// One open session row as sessions.json keeps it, so the next app start brings the row back.
public struct OpenSession: Equatable, Sendable, Identifiable {
    /// The session token: row identity, layouts, membership and user name.
    public let token: String
    /// `id` is the token; `endedAt` is the tracker's `statusSince`, so an unchanged row saves the same value.
    public var record: SessionRecord
    public var lastPid: Int32?
    /// The process ran at save time.
    public var wasRunning: Bool
    /// A conversation of the row got a prompt outside the history.
    public var isPrompted: Bool
    public var pausePending: Bool
    /// The status was `limit` with a turn the limit cut short.
    public var limitInterrupted: Bool
    /// From `LimitTiming` at save time.
    public var limitResetsAt: Date?
    public var autoResumeOptedOut: Bool
    public var claudeTitle: String?
    /// Claude session id -> history record id, for conversations a `/clear` handed to the history.
    public var archivedSessionIDs: [String: String]
    /// The row's start; the header's "since" counts from it.
    public var since: Date

    public var id: String { token }

    public init(
        token: String,
        record: SessionRecord,
        lastPid: Int32? = nil,
        wasRunning: Bool,
        isPrompted: Bool,
        pausePending: Bool = false,
        limitInterrupted: Bool = false,
        limitResetsAt: Date? = nil,
        autoResumeOptedOut: Bool = false,
        claudeTitle: String? = nil,
        archivedSessionIDs: [String: String] = [:],
        since: Date
    ) {
        self.token = token
        self.record = record
        self.lastPid = lastPid
        self.wasRunning = wasRunning
        self.isPrompted = isPrompted
        self.pausePending = pausePending
        self.limitInterrupted = limitInterrupted
        self.limitResetsAt = limitResetsAt
        self.autoResumeOptedOut = autoResumeOptedOut
        self.claudeTitle = claudeTitle
        self.archivedSessionIDs = archivedSessionIDs
        self.since = since
    }
}

/// The view state of an app run that the next start restores.
public struct RunView: Equatable, Sendable {
    public var selectedToken: String?
    /// Side-by-side columns added and closed on the active layout.
    public var columns: SplitColumns
    public var temporaryLayout: SavedLayout?
    /// The "all open" layout's columns and rows; nil keeps the app's default.
    public var allOpenLayout: SavedLayout?
    public var page: Int
    public var stickyToken: String?

    public init(
        selectedToken: String? = nil,
        columns: SplitColumns = SplitColumns(),
        temporaryLayout: SavedLayout? = nil,
        allOpenLayout: SavedLayout? = nil,
        page: Int = 0,
        stickyToken: String? = nil
    ) {
        self.selectedToken = selectedToken
        self.columns = columns
        self.temporaryLayout = temporaryLayout
        self.allOpenLayout = allOpenLayout
        self.page = page
        self.stickyToken = stickyToken
    }
}

/// The previous run, kept until its rows exist again, so a quit or crash during the restore loses nothing.
public struct PendingRestore: Equatable, Sendable {
    public var rows: [OpenSession]
    public var view: RunView?

    public init(rows: [OpenSession], view: RunView?) {
        self.rows = rows
        self.view = view
    }
}

/// Lenient: a row without token or valid record fails to decode (the archive drops it); other broken fields
/// read as their defaults.
extension OpenSession: Codable {
    private enum CodingKeys: String, CodingKey {
        case token, record, lastPid, wasRunning, isPrompted, pausePending, limitInterrupted, limitResetsAt
        case autoResumeOptedOut, claudeTitle, archivedSessionIDs, since
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let token = try c.decode(String.self, forKey: .token)
        guard !token.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .token, in: c, debugDescription: "empty token")
        }
        let record = try c.decode(SessionRecord.self, forKey: .record)
        func lenient<T: Decodable>(_ type: T.Type, _ key: CodingKeys) -> T? {
            (try? c.decodeIfPresent(type, forKey: key)) ?? nil
        }
        self.init(
            token: token,
            record: record,
            lastPid: lenient(Int32.self, .lastPid),
            wasRunning: lenient(Bool.self, .wasRunning) ?? false,
            isPrompted: lenient(Bool.self, .isPrompted) ?? false,
            pausePending: lenient(Bool.self, .pausePending) ?? false,
            limitInterrupted: lenient(Bool.self, .limitInterrupted) ?? false,
            limitResetsAt: lenient(Date.self, .limitResetsAt),
            autoResumeOptedOut: lenient(Bool.self, .autoResumeOptedOut) ?? false,
            claudeTitle: lenient(String.self, .claudeTitle),
            archivedSessionIDs: lenient([String: String].self, .archivedSessionIDs) ?? [:],
            since: lenient(Date.self, .since) ?? record.startedAt
        )
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(token, forKey: .token)
        try c.encode(record, forKey: .record)
        try c.encodeIfPresent(lastPid, forKey: .lastPid)
        try c.encode(wasRunning, forKey: .wasRunning)
        try c.encode(isPrompted, forKey: .isPrompted)
        try c.encode(pausePending, forKey: .pausePending)
        try c.encode(limitInterrupted, forKey: .limitInterrupted)
        try c.encodeIfPresent(limitResetsAt, forKey: .limitResetsAt)
        try c.encode(autoResumeOptedOut, forKey: .autoResumeOptedOut)
        try c.encodeIfPresent(claudeTitle, forKey: .claudeTitle)
        try c.encode(archivedSessionIDs, forKey: .archivedSessionIDs)
        try c.encode(since, forKey: .since)
    }
}

/// Lenient: every broken field reads as its default; tokens are kept even when no row has them (the app drops
/// unknown ones when it applies the view).
extension RunView: Codable {
    private enum CodingKeys: String, CodingKey {
        case selectedToken, columns, temporaryLayout, allOpenLayout, page, stickyToken
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func lenient<T: Decodable>(_ type: T.Type, _ key: CodingKeys) -> T? {
            (try? c.decodeIfPresent(type, forKey: key)) ?? nil
        }
        self.init(
            selectedToken: lenient(String.self, .selectedToken),
            columns: lenient(SplitColumns.self, .columns) ?? SplitColumns(),
            temporaryLayout: lenient(SavedLayout.self, .temporaryLayout),
            allOpenLayout: lenient(SavedLayout.self, .allOpenLayout),
            page: max(lenient(Int.self, .page) ?? 0, 0),
            stickyToken: lenient(String.self, .stickyToken)
        )
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(selectedToken, forKey: .selectedToken)
        try c.encode(columns, forKey: .columns)
        try c.encodeIfPresent(temporaryLayout, forKey: .temporaryLayout)
        try c.encodeIfPresent(allOpenLayout, forKey: .allOpenLayout)
        try c.encode(page, forKey: .page)
        try c.encodeIfPresent(stickyToken, forKey: .stickyToken)
    }
}

extension PendingRestore: Codable {
    private enum CodingKeys: String, CodingKey {
        case rows, view
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            rows: (try? c.decodeIfPresent([LossyOpenSession].self, forKey: .rows))?.compactMap(\.row) ?? [],
            view: (try? c.decodeIfPresent(RunView.self, forKey: .view)) ?? nil
        )
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(rows, forKey: .rows)
        try c.encodeIfPresent(view, forKey: .view)
    }
}

/// Lenient: an added column without token is dropped, closed tokens are a list.
extension SplitColumns: Codable {
    private enum CodingKeys: String, CodingKey {
        case added, closed
    }

    private struct StoredColumn: Codable {
        let token: String
        let after: String?
    }

    private struct LossyColumn: Decodable {
        let column: StoredColumn?

        init(from decoder: Decoder) throws {
            column = try? StoredColumn(from: decoder)
        }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let added = (try? c.decodeIfPresent([LossyColumn].self, forKey: .added))?
            .compactMap(\.column)
            .filter { !$0.token.isEmpty }
            .map { AddedColumn(token: $0.token, after: $0.after) } ?? []
        let closed = (try? c.decodeIfPresent([String].self, forKey: .closed)) ?? nil
        self.init(added: added, closed: Set(closed ?? []))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(added.map { StoredColumn(token: $0.token, after: $0.after) }, forKey: .added)
        try c.encode(closed.sorted(), forKey: .closed)
    }
}

struct LossyOpenSession: Decodable {
    let row: OpenSession?

    init(from decoder: Decoder) throws {
        row = try? OpenSession(from: decoder)
    }
}
