import Foundation

/// The content of sessions.json: the history, the sessions of the current app run and the restore offer.
public struct SessionArchive: Equatable, Sendable {
    public static let currentVersion = 1
    public static let historyLimit = 500
    public static let offerLimit = 50

    /// Ended sessions, newest first.
    public var history: [SessionRecord]
    /// The sessions open in this app run, in start order.
    public var currentRun: [SessionRecord]
    /// Sessions of earlier runs that were neither restored nor discarded.
    public var restoreOffer: [SessionRecord]

    public init(history: [SessionRecord] = [], currentRun: [SessionRecord] = [], restoreOffer: [SessionRecord] = []) {
        self.history = history
        self.currentRun = currentRun
        self.restoreOffer = restoreOffer
    }

    /// Called once at app start: the sessions of the previous run join the restore offer.
    /// A Claude session id appears there once (the record that ended later wins); above `offerLimit` the records
    /// that ended first move to the history.
    public mutating func beginRun() {
        var offer: [SessionRecord] = []
        for record in restoreOffer + currentRun {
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
        currentRun = []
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

    /// Records a closed session: it leaves the current run and becomes the newest history entry.
    public mutating func close(_ record: SessionRecord) {
        currentRun.removeAll { $0.id == record.id }
        history.insert(record, at: 0)
        capHistory()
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
        Set((history + currentRun + restoreOffer).compactMap { $0.baseline?.snapshotID })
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

/// Lenient: a record that fails to decode is dropped, a missing list is empty.
extension SessionArchive: Codable {
    private enum CodingKeys: String, CodingKey {
        case version, history, currentRun, restoreOffer
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func records(_ key: CodingKeys) throws -> [SessionRecord] {
            try c.decodeIfPresent([LossyRecord].self, forKey: key)?.compactMap(\.record) ?? []
        }
        self.init(
            history: try records(.history),
            currentRun: try records(.currentRun),
            restoreOffer: try records(.restoreOffer)
        )
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(Self.currentVersion, forKey: .version)
        try c.encode(history, forKey: .history)
        try c.encode(currentRun, forKey: .currentRun)
        try c.encode(restoreOffer, forKey: .restoreOffer)
    }
}

private struct LossyRecord: Decodable {
    let record: SessionRecord?

    init(from decoder: Decoder) throws {
        record = try? SessionRecord(from: decoder)
    }
}
