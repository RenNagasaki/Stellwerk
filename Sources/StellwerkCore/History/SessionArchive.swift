import Foundation

/// The content of sessions.json: the history, the open rows and view of the current app run and the restore offer.
public struct SessionArchive: Equatable, Sendable {
    /// Version 2 adds `openRows`, `currentView` and `pendingRestore`; without them the file is written as version 1.
    /// The version 1 key `currentRun` is only read, into the restore offer.
    public static let currentVersion = 2
    public static let historyLimit = 500
    public static let offerLimit = 50

    /// Ended sessions, newest first.
    public var history: [SessionRecord]
    /// Sessions of earlier runs that were neither restored nor discarded.
    public var restoreOffer: [SessionRecord]
    /// The open rows of this app run, in session order.
    public var openRows: [OpenSession]
    public var currentView: RunView?
    /// The previous run until its rows exist again.
    public var pendingRestore: PendingRestore?

    public init(
        history: [SessionRecord] = [],
        restoreOffer: [SessionRecord] = [],
        openRows: [OpenSession] = [],
        currentView: RunView? = nil,
        pendingRestore: PendingRestore? = nil
    ) {
        self.history = history
        self.restoreOffer = restoreOffer
        self.openRows = openRows
        self.currentView = currentView
        self.pendingRestore = pendingRestore
    }

    /// Called once at app start: the open rows and view of the previous run become `pendingRestore`. Without
    /// open rows or view an earlier `pendingRestore` stays: that restore never finished.
    public mutating func beginRun() {
        guard !openRows.isEmpty || currentView != nil else { return }
        pendingRestore = PendingRestore(rows: openRows, view: currentView)
        openRows = []
        currentView = nil
    }

    /// The restore of `pendingRestore` is done: the new open rows and view are written, leftovers join the offer
    /// and the history, and `pendingRestore` is cleared, all in one mutation.
    public mutating func restoreApplied(
        openRows: [OpenSession], view: RunView?, offer: [SessionRecord], history: [SessionRecord]
    ) {
        self.openRows = openRows
        currentView = view
        pendingRestore = nil
        moveToHistory(history)
        addToOffer(offer)
    }

    /// A closed open row: it leaves the open rows and its record becomes the newest history entry.
    public mutating func closeOpen(token: String, record: SessionRecord) {
        openRows.removeAll { $0.token == token }
        history.insert(record, at: 0)
        capHistory()
    }

    /// A Claude session id appears in the offer once (the record that ended later wins); above `offerLimit` the
    /// records that ended first move to the history.
    private mutating func addToOffer(_ records: [SessionRecord]) {
        var offer: [SessionRecord] = []
        for record in restoreOffer + records {
            guard let resumeID = record.resumeSessionID,
                  let index = offer.firstIndex(where: { $0.resumeSessionID == resumeID })
            else {
                offer.append(record)
                continue
            }
            if record.endedAt >= offer[index].endedAt {
                offer.remove(at: index)
                offer.append(record)
            }
        }
        if offer.count > Self.offerLimit {
            let overflow = offer.enumerated()
                .sorted { ($0.element.endedAt, $0.offset) < ($1.element.endedAt, $1.offset) }
                .prefix(offer.count - Self.offerLimit)
            let movedIDs = Set(overflow.map(\.element.id))
            moveToHistory(overflow.map(\.element))
            offer.removeAll { movedIDs.contains($0.id) }
        }
        restoreOffer = offer
    }

    /// Removes records from the offer once their sessions were started again.
    public mutating func restored(ids: Set<String>) {
        restoreOffer.removeAll { ids.contains($0.id) }
    }

    /// Moves every offer record not in `keeping` to the history.
    public mutating func discardOffer(keeping: Set<String> = []) {
        let discarded = restoreOffer.filter { !keeping.contains($0.id) }
        restoreOffer.removeAll { !keeping.contains($0.id) }
        moveToHistory(discarded)
    }

    public mutating func removeFromHistory(id: String) {
        history.removeAll { $0.id == id }
    }

    public mutating func takeFromHistory(id: String) -> SessionRecord? {
        guard let index = history.firstIndex(where: { $0.id == id }) else { return nil }
        return history.remove(at: index)
    }

    /// Snapshot folders still referenced by a baseline; every other snapshot folder may be pruned.
    public var snapshotIDsInUse: Set<String> {
        let open = (openRows + (pendingRestore?.rows ?? [])).map(\.record)
        return Set((history + restoreOffer + open).compactMap { $0.baseline?.snapshotID })
    }

    /// Inserts by `endedAt` so the history stays newest first; existing entries keep their order.
    private mutating func moveToHistory(_ records: [SessionRecord]) {
        let sorted = records.enumerated()
            .sorted { ($1.element.endedAt, $0.offset) < ($0.element.endedAt, $1.offset) }
            .map(\.element)
        for record in sorted {
            let index = history.firstIndex { $0.endedAt < record.endedAt } ?? history.endIndex
            history.insert(record, at: index)
        }
        capHistory()
    }

    private mutating func capHistory() {
        if history.count > Self.historyLimit {
            history.removeLast(history.count - Self.historyLimit)
        }
    }
}

/// Lenient: a record or row that fails to decode is dropped, a missing list is empty, a broken view or pending
/// restore is nil. The version 2 keys are read only from a version 2 file; the records of a `currentRun` (written
/// by version 1) join the restore offer.
extension SessionArchive: Codable {
    private enum CodingKeys: String, CodingKey {
        case version, history, currentRun, restoreOffer, openRows, currentView, pendingRestore
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let version = (try? c.decodeIfPresent(Int.self, forKey: .version)) ?? nil
        func records(_ key: CodingKeys) throws -> [SessionRecord] {
            try c.decodeIfPresent([LossyRecord].self, forKey: key)?.compactMap(\.record) ?? []
        }
        let readsOpenRows = (version ?? 1) >= 2
        self.init(
            history: try records(.history),
            restoreOffer: try records(.restoreOffer),
            openRows: readsOpenRows
                ? ((try? c.decodeIfPresent([LossyOpenSession].self, forKey: .openRows))?.compactMap(\.row) ?? [])
                : [],
            currentView: readsOpenRows ? ((try? c.decodeIfPresent(RunView.self, forKey: .currentView)) ?? nil) : nil,
            pendingRestore: readsOpenRows
                ? ((try? c.decodeIfPresent(PendingRestore.self, forKey: .pendingRestore)) ?? nil)
                : nil
        )
        addToOffer(try records(.currentRun))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        let hasOpenRows = !openRows.isEmpty || currentView != nil || pendingRestore != nil
        try c.encode(hasOpenRows ? Self.currentVersion : 1, forKey: .version)
        try c.encode(history, forKey: .history)
        try c.encode(restoreOffer, forKey: .restoreOffer)
        guard hasOpenRows else { return }
        try c.encode(openRows, forKey: .openRows)
        try c.encodeIfPresent(currentView, forKey: .currentView)
        try c.encodeIfPresent(pendingRestore, forKey: .pendingRestore)
    }
}

private struct LossyRecord: Decodable {
    let record: SessionRecord?

    init(from decoder: Decoder) throws {
        record = try? SessionRecord(from: decoder)
    }
}
