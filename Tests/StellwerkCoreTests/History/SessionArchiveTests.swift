import Foundation
import Testing
@testable import StellwerkCore

private func record(_ id: String, _ ended: TimeInterval, _ resume: String? = nil, snapshot: String? = nil) -> SessionRecord {
    HistoryFixtures.record(id, ended: ended, resume: resume, snapshot: snapshot)
}

private func ids(_ records: [SessionRecord]) -> [String] {
    records.map(\.id)
}

private func fullRecord() -> SessionRecord {
    SessionRecord(
        id: "rec-1",
        resumeSessionID: "11111111-2222-4333-8444-555555555555",
        folder: "/work/shop/api",
        workingRoot: "/work/shop",
        isIndependent: false,
        groupID: WorkspaceFixtures.groupID(4),
        userName: "Payment fix",
        name: "Fix payment API",
        lastActivity: .tool(name: "Bash", summary: "swift test"),
        outcome: .limit,
        startedAt: Date(timeIntervalSince1970: 1_800_000_000),
        endedAt: Date(timeIntervalSince1970: 1_800_003_600),
        baseline: ChangesBaseline(snapshotID: "snap-1", tree: "4b825dc642cb6eb9a060e54bf8d69288fbee4904",
                                  workingRoot: "/work/shop")
    )
}

private func decode(_ json: String) throws -> SessionArchive {
    try JSONDecoder().decode(SessionArchive.self, from: Data(json.utf8))
}

@Suite struct SessionArchiveTests {
    @Test func roundTripKeepsEveryFieldAndWritesVersion1() throws {
        let failed = SessionRecord(
            id: "rec-2", resumeSessionID: nil, folder: "/scratch/s1", isIndependent: true, name: "s1",
            lastActivity: .failure(.signal(15), text: "Terminated"), outcome: .error,
            startedAt: Date(timeIntervalSince1970: 1_800_000_010), endedAt: Date(timeIntervalSince1970: 1_800_000_020)
        )
        let waiting = SessionRecord(
            id: "rec-3", resumeSessionID: "abc", folder: "/work/tool", name: "tool",
            lastActivity: .waiting(reason: "permission", summary: "rm -rf build"), outcome: .paused,
            startedAt: Date(timeIntervalSince1970: 1_800_000_030), endedAt: Date(timeIntervalSince1970: 1_800_000_040)
        )
        let archive = SessionArchive(history: [fullRecord()], currentRun: [failed], restoreOffer: [waiting])
        let data = try JSONEncoder().encode(archive)
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["version"] as? Int == 1)
        #expect(try JSONDecoder().decode(SessionArchive.self, from: data) == archive)
    }

    @Test func unknownOutcomeDecodesAsDoneAndRecordsWithoutFolderOrDatesAreDropped() throws {
        let archive = try decode("""
        {"version":1,
         "history":[{"id":"a","folder":"/work/a","name":"A","outcome":"vanished","startedAt":0,"endedAt":10},
                    {"id":"b","name":"B","outcome":"done","startedAt":0,"endedAt":10},
                    {"id":"c","folder":"","startedAt":0,"endedAt":10},
                    {"id":"d","folder":"/work/d","startedAt":0},
                    {"id":"e","folder":"/work/e","startedAt":0,"endedAt":20,"lastActivity":{"weird":1}},
                    42],
         "restoreOffer":[{"folder":"/work/f","startedAt":0,"endedAt":10}]}
        """)
        #expect(ids(archive.history) == ["a", "e"])
        #expect(archive.history[0].outcome == .done)
        #expect(archive.history[1].name == "e")
        #expect(archive.history[1].lastActivity == nil)
        #expect(archive.currentRun == [])
        #expect(archive.restoreOffer == [])
    }

    @Test func beginRunMovesTheCurrentRunIntoTheOfferAndTheNewerRecordWins() {
        var archive = SessionArchive(
            currentRun: [record("c", 300, "X"), record("d", 400), record("e", 50, "Y")],
            restoreOffer: [record("a", 100, "X"), record("b", 200), record("f", 90, "Y")]
        )
        archive.beginRun()
        #expect(ids(archive.restoreOffer) == ["b", "f", "c", "d"])
        #expect(archive.currentRun == [])
        #expect(archive.history == [])
    }

    @Test func recordsWithoutResumeIDAreNeverMerged() {
        var archive = SessionArchive(currentRun: [record("b", 20)], restoreOffer: [record("a", 10)])
        archive.beginRun()
        #expect(ids(archive.restoreOffer) == ["a", "b"])
    }

    @Test func offerAboveFiftyMovesTheOldestToTheHistory() {
        let offer = (0..<49).map { record("o\($0)", Double(1_000 + $0)) }
        var archive = SessionArchive(
            history: [record("h0", 40), record("h1", 20)],
            currentRun: [record("c0", 10), record("c1", 2_000), record("c2", 1_000.5)],
            restoreOffer: offer
        )
        archive.beginRun()
        #expect(archive.restoreOffer.count == 50)
        #expect(ids(archive.restoreOffer) == ids(Array(offer.dropFirst())) + ["c1", "c2"])
        #expect(ids(archive.history) == ["o0", "h0", "h1", "c0"])
    }

    @Test func closePrependsAndLeavesTheCurrentRun() {
        var archive = SessionArchive(history: [record("h0", 500)], currentRun: [record("a", 100), record("b", 200)])
        archive.close(record("a", 50))
        #expect(ids(archive.history) == ["a", "h0"])
        #expect(archive.history[0].endedAt == Date(timeIntervalSince1970: 50))
        #expect(ids(archive.currentRun) == ["b"])
    }

    @Test func historyKeepsTheNewest500() {
        var archive = SessionArchive(history: (0..<500).map { record("h\($0)", Double(10_000 - $0)) })
        archive.close(record("new", 20_000))
        #expect(archive.history.count == 500)
        #expect(archive.history.first?.id == "new")
        #expect(archive.history.last?.id == "h498")
        #expect(!archive.history.contains { $0.id == "h499" })
    }

    @Test func discardOfferMovesTheRestToTheHistoryByEndTime() {
        var archive = SessionArchive(
            history: [record("h0", 25), record("h1", 10)],
            restoreOffer: [record("r1", 5), record("r2", 30), record("r3", 20), record("r4", 15)]
        )
        archive.discardOffer(keeping: ["r3"])
        #expect(ids(archive.restoreOffer) == ["r3"])
        #expect(ids(archive.history) == ["r2", "h0", "r4", "h1", "r1"])

        archive.discardOffer()
        #expect(archive.restoreOffer == [])
        #expect(ids(archive.history) == ["r2", "h0", "r3", "r4", "h1", "r1"])
    }

    @Test func discardOfferRespectsTheHistoryCap() {
        var archive = SessionArchive(
            history: (0..<500).map { record("h\($0)", Double(10_000 - $0)) },
            restoreOffer: [record("old", 1), record("new", 50_000)]
        )
        archive.discardOffer()
        #expect(archive.history.count == 500)
        #expect(archive.history.first?.id == "new")
        #expect(archive.history.last?.id == "h498")
        #expect(!archive.history.contains { $0.id == "old" })
    }

    @Test func restoredRemovesOnlyTheGivenOfferRecords() {
        var archive = SessionArchive(restoreOffer: [record("a", 1), record("b", 2), record("c", 3)])
        archive.restored(ids: ["a", "c", "zz"])
        #expect(ids(archive.restoreOffer) == ["b"])
        #expect(archive.history == [])
    }

    @Test func takeAndRemoveFromHistory() {
        var archive = SessionArchive(history: [record("a", 3, "X"), record("b", 2), record("c", 1)])
        let taken = archive.takeFromHistory(id: "a")
        #expect(taken?.id == "a")
        #expect(taken?.resumeSessionID == "X")
        #expect(archive.takeFromHistory(id: "a") == nil)
        archive.removeFromHistory(id: "c")
        archive.removeFromHistory(id: "missing")
        #expect(ids(archive.history) == ["b"])
    }

    @Test func snapshotIDsInUseCoverHistoryCurrentRunAndOffer() {
        let archive = SessionArchive(
            history: [record("a", 1, snapshot: "s1"), record("b", 2)],
            currentRun: [record("c", 3, snapshot: "s2")],
            restoreOffer: [record("d", 4, snapshot: "s3"), record("e", 5, snapshot: "s1")]
        )
        #expect(archive.snapshotIDsInUse == ["s1", "s2", "s3"])
        #expect(SessionArchive().snapshotIDsInUse == [])
    }
}
