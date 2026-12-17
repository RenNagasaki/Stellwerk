import Foundation
import Testing
@testable import StellwerkCore

private let base = Date(timeIntervalSince1970: 1_800_000_000)

func openRow(
    _ token: String,
    resume: String? = nil,
    folder: String = "/work/shop",
    outcome: SessionOutcome = .done,
    wasRunning: Bool = true,
    isPrompted: Bool = true,
    pausePending: Bool = false,
    limitInterrupted: Bool = false,
    limitResetsAt: Date? = nil,
    snapshot: String? = nil
) -> OpenSession {
    OpenSession(
        token: token,
        record: SessionRecord(
            id: token, resumeSessionID: resume, folder: folder, name: token, outcome: outcome,
            startedAt: base, endedAt: base.addingTimeInterval(60),
            baseline: snapshot.map { ChangesBaseline(snapshotID: $0, tree: "tree-\($0)", workingRoot: folder) }
        ),
        wasRunning: wasRunning,
        isPrompted: isPrompted,
        pausePending: pausePending,
        limitInterrupted: limitInterrupted,
        limitResetsAt: limitResetsAt,
        since: base.addingTimeInterval(-300)
    )
}

private func fullRow() -> OpenSession {
    OpenSession(
        token: "tok-1",
        record: SessionRecord(
            id: "tok-1", resumeSessionID: "11111111-2222-4333-8444-555555555555", folder: "/work/shop/api",
            workingRoot: "/work/shop", groupID: WorkspaceFixtures.groupID(2), userName: "Payment fix",
            name: "Fix payment API", lastActivity: .answer("Done."), outcome: .limit,
            startedAt: base, endedAt: base.addingTimeInterval(120),
            baseline: ChangesBaseline(snapshotID: "snap-1", tree: "4b825dc642cb6eb9a060e54bf8d69288fbee4904",
                                      workingRoot: "/work/shop")
        ),
        lastPid: 4242,
        wasRunning: true,
        isPrompted: true,
        pausePending: true,
        limitInterrupted: true,
        limitResetsAt: base.addingTimeInterval(3600),
        autoResumeOptedOut: true,
        claudeTitle: "Fix payment API",
        archivedSessionIDs: ["old-session": "rec-9"],
        since: base.addingTimeInterval(-900)
    )
}

private func fullView() -> RunView {
    var columns = SplitColumns()
    columns.add("tok-2", after: "tok-1")
    columns.add("tok-3", after: nil)
    columns.close("tok-4")
    return RunView(
        selectedToken: "tok-2",
        columns: columns,
        temporaryLayout: SavedLayout(id: WorkspaceFixtures.layoutID(1), name: "", source: .waitingOnly, columns: 3,
                                     rows: 1, equalWidths: false),
        allOpenLayout: SavedLayout(id: WorkspaceFixtures.layoutID(2), name: "", source: .allOpen, columns: 4, rows: 2),
        page: 1,
        stickyToken: "tok-3"
    )
}

private func decode(_ json: String) throws -> SessionArchive {
    try JSONDecoder().decode(SessionArchive.self, from: Data(json.utf8))
}

private func roundTrip(_ archive: SessionArchive) throws -> (SessionArchive, [String: Any]) {
    let data = try JSONEncoder().encode(archive)
    let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    return (try JSONDecoder().decode(SessionArchive.self, from: data), object)
}

@Suite struct OpenRowsArchiveTests {
    @Test func versionTwoRoundTripKeepsRowsViewAndPendingRestore() throws {
        let archive = SessionArchive(
            history: [HistoryFixtures.record("h1", ended: 1_800_000_500)],
            openRows: [fullRow(), openRow("tok-2", isPrompted: false)],
            currentView: fullView(),
            pendingRestore: PendingRestore(rows: [openRow("tok-9", resume: "r9")], view: RunView(page: 2))
        )
        let (decoded, object) = try roundTrip(archive)
        #expect(object["version"] as? Int == 2)
        #expect(decoded == archive)
    }

    @Test func archiveWithoutOpenDataIsWrittenAsVersionOneWithoutTheNewKeys() throws {
        let archive = SessionArchive(restoreOffer: [HistoryFixtures.record("c1", ended: 1_800_000_100)])
        let (decoded, object) = try roundTrip(archive)
        #expect(object["version"] as? Int == 1)
        #expect(Set(object.keys) == ["version", "history", "restoreOffer"])
        #expect(decoded == archive)
    }

    @Test func aViewAloneMakesVersionTwo() throws {
        let (decoded, object) = try roundTrip(SessionArchive(currentView: RunView(selectedToken: "a")))
        #expect(object["version"] as? Int == 2)
        #expect(decoded.currentView == RunView(selectedToken: "a"))
    }

    @Test func versionOneFileOpensWithItsCurrentRunInTheOffer() throws {
        var archive = try decode("""
        {"version":1,"history":[],"restoreOffer":[],
         "currentRun":[{"id":"a","resumeSessionID":"ra","folder":"/work/a","name":"A","outcome":"done",
                        "startedAt":0,"endedAt":10},
                       {"id":"b","folder":"/work/b","name":"B","outcome":"paused","startedAt":0,"endedAt":20}],
         "openRows":[{"token":"x","record":{"id":"x","folder":"/work/x","startedAt":0,"endedAt":1},"since":0}]}
        """)
        #expect(archive.openRows.isEmpty)
        #expect(archive.restoreOffer.map(\.id) == ["a", "b"])
        archive.beginRun()
        #expect(archive.restoreOffer.map(\.id) == ["a", "b"])
        #expect(archive.pendingRestore == nil)
    }

    @Test func brokenRowsAreDroppedAndBrokenFieldsReadAsDefaults() throws {
        let archive = try decode("""
        {"version":2,
         "openRows":[{"token":"a","record":{"id":"a","folder":"/work/a","startedAt":0,"endedAt":10},
                      "since":5,"lastPid":"x","wasRunning":"yes","limitResetsAt":"soon","archivedSessionIDs":[1]},
                     {"token":"","record":{"id":"b","folder":"/work/b","startedAt":0,"endedAt":10},"since":0},
                     {"token":"c","record":{"id":"c","startedAt":0,"endedAt":10},"since":0},
                     {"token":"d","record":{"id":"d","folder":"/work/d","startedAt":3,"endedAt":10}},
                     "oops"],
         "currentView":{"selectedToken":7,"page":-3,
                        "columns":{"added":[{"token":"t1","after":"t0"},{"after":"t1"},{"token":""}],"closed":["t5"]}},
         "pendingRestore":"broken"}
        """)
        #expect(archive.openRows.map(\.token) == ["a", "d"])
        let a = archive.openRows[0]
        #expect(a.lastPid == nil)
        #expect(!a.wasRunning)
        #expect(!a.isPrompted)
        #expect(a.limitResetsAt == nil)
        #expect(a.archivedSessionIDs.isEmpty)
        #expect(a.since == Date(timeIntervalSinceReferenceDate: 5))
        #expect(archive.openRows[1].since == Date(timeIntervalSinceReferenceDate: 3))
        #expect(archive.currentView == RunView(
            columns: SplitColumns(added: [AddedColumn(token: "t1", after: "t0")], closed: ["t5"]), page: 0
        ))
        #expect(archive.pendingRestore == nil)
    }

    @Test func newerFieldsOfAnUnknownViewAreTolerated() throws {
        let archive = try decode("""
        {"version":2,"currentView":{"selectedToken":"gone","stickyToken":"gone","future":true}}
        """)
        #expect(archive.currentView == RunView(selectedToken: "gone", stickyToken: "gone"))
    }

    // MARK: Run lifecycle

    @Test func beginRunMovesRowsAndViewIntoThePendingRestoreNotTheOffer() {
        var archive = SessionArchive(
            restoreOffer: [HistoryFixtures.record("o1", ended: 1_800_000_050)],
            openRows: [openRow("a", resume: "ra"), openRow("b")],
            currentView: RunView(selectedToken: "b")
        )
        archive.beginRun()
        #expect(archive.pendingRestore == PendingRestore(
            rows: [openRow("a", resume: "ra"), openRow("b")], view: RunView(selectedToken: "b")
        ))
        #expect(archive.openRows.isEmpty)
        #expect(archive.currentView == nil)
        #expect(archive.restoreOffer.map(\.id) == ["o1"])
    }

    @Test func beginRunKeepsAnUnfinishedPendingRestore() {
        let pending = PendingRestore(rows: [openRow("a", snapshot: "s-a")], view: RunView(page: 1))
        var archive = SessionArchive(pendingRestore: pending)
        archive.beginRun()
        #expect(archive.pendingRestore == pending)
        archive.beginRun()
        #expect(archive.pendingRestore == pending)
    }

    @Test func beginRunWithoutAnyOpenDataLeavesNoPendingRestore() {
        var archive = SessionArchive()
        archive.beginRun()
        #expect(archive.pendingRestore == nil)
    }

    @Test func restoreAppliedWritesRowsAndViewAndAddsLeftoversInOneStep() {
        var archive = SessionArchive(
            history: [HistoryFixtures.record("h-new", ended: 1_800_000_900),
                      HistoryFixtures.record("h-old", ended: 1_800_000_100)],
            restoreOffer: [HistoryFixtures.record("o-old", ended: 1_800_000_200, resume: "shared")],
            pendingRestore: PendingRestore(rows: [openRow("a")], view: nil)
        )
        archive.restoreApplied(
            openRows: [openRow("a")],
            view: RunView(selectedToken: "a"),
            offer: [HistoryFixtures.record("o-new", ended: 1_800_000_300, resume: "shared"),
                    HistoryFixtures.record("o-2", ended: 1_800_000_250, resume: "other")],
            history: [HistoryFixtures.record("h-mid", ended: 1_800_000_500)]
        )
        #expect(archive.openRows == [openRow("a")])
        #expect(archive.currentView == RunView(selectedToken: "a"))
        #expect(archive.pendingRestore == nil)
        #expect(archive.restoreOffer.map(\.id) == ["o-new", "o-2"])
        #expect(archive.history.map(\.id) == ["h-new", "h-mid", "h-old"])
    }

    @Test func restoreAppliedKeepsTheNewerOfferRecordOfAResumeID() {
        var archive = SessionArchive(
            restoreOffer: [HistoryFixtures.record("o-newer", ended: 1_800_000_900, resume: "shared")]
        )
        archive.restoreApplied(
            openRows: [], view: nil,
            offer: [HistoryFixtures.record("o-older", ended: 1_800_000_100, resume: "shared")], history: []
        )
        #expect(archive.restoreOffer.map(\.id) == ["o-newer"])
    }

    @Test func restoreAppliedCapsTheOfferAtFiftyAndMovesTheOldestToTheHistory() {
        var archive = SessionArchive(
            restoreOffer: (0..<49).map { HistoryFixtures.record("o\($0)", ended: 1_800_000_000 + Double($0) * 10) }
        )
        archive.restoreApplied(
            openRows: [], view: nil,
            offer: [HistoryFixtures.record("late", ended: 1_800_009_000),
                    HistoryFixtures.record("early", ended: 1_799_000_000)],
            history: []
        )
        #expect(archive.restoreOffer.count == SessionArchive.offerLimit)
        #expect(archive.restoreOffer.first?.id == "o0")
        #expect(archive.restoreOffer.last?.id == "late")
        #expect(archive.history.map(\.id) == ["early"])
    }

    @Test func closeOpenRemovesTheRowAndPrependsItsRecord() {
        var archive = SessionArchive(
            history: [HistoryFixtures.record("h1", ended: 1_800_000_900)],
            openRows: [openRow("a"), openRow("b")]
        )
        let record = HistoryFixtures.record("a", ended: 1_800_000_100, resume: "ra")
        archive.closeOpen(token: "a", record: record)
        #expect(archive.openRows.map(\.token) == ["b"])
        #expect(archive.history.map(\.id) == ["a", "h1"])
    }

    @Test func closeOpenRespectsTheHistoryCap() {
        var archive = SessionArchive(
            history: (0..<SessionArchive.historyLimit).map { HistoryFixtures.record("h\($0)", ended: 1_800_000_000) },
            openRows: [openRow("a")]
        )
        archive.closeOpen(token: "a", record: HistoryFixtures.record("a", ended: 1_800_000_100))
        #expect(archive.history.count == SessionArchive.historyLimit)
        #expect(archive.history.first?.id == "a")
        #expect(archive.history.last?.id == "h498")
    }

    @Test func snapshotIDsInUseCoverOpenRowsAndThePendingRestore() {
        let archive = SessionArchive(
            history: [HistoryFixtures.record("h", ended: 1, snapshot: "s-h")],
            restoreOffer: [HistoryFixtures.record("o", ended: 1, snapshot: "s-o")],
            openRows: [openRow("a", snapshot: "s-a"), openRow("b")],
            pendingRestore: PendingRestore(rows: [openRow("p", snapshot: "s-p")], view: nil)
        )
        #expect(archive.snapshotIDsInUse == ["s-h", "s-o", "s-a", "s-p"])
    }

    @Test func fileStoreAcceptsVersionTwo() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("open-rows-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let archive = SessionArchive(openRows: [fullRow()], currentView: fullView())
        let first = FileSessionArchiveStore(directory: directory)
        _ = first.load()
        try first.save(archive)
        first.close()
        let second = FileSessionArchiveStore(directory: directory)
        #expect(second.load() == archive)
        #expect(!second.isReadOnly)
    }
}
