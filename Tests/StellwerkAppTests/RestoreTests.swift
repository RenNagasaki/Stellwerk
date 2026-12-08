import Darwin
import Foundation
@testable import Stellwerk
import StellwerkCore
import Testing

/// Runs `body` with a live harness whose session archive is `sessions.json` in its temp folder.
@MainActor
func withFileArchive(_ body: (AppHarness, URL) async throws -> Void) async throws {
    let harness = try AppHarness(live: true)
    let directory = harness.root.appendingPathComponent("archive", isDirectory: true)
    harness.archiveStore = FileSessionArchiveStore(directory: directory, timeZone: harness.timeZone)
    _ = harness.replaceModel()
    do {
        try await harness.start()
        try await body(harness, directory)
    } catch {
        await harness.tearDown()
        harness.archiveStore.close()
        throw error
    }
    await harness.tearDown()
    harness.archiveStore.close()
}

extension AppHarness {
    /// Lets the archive model's pending save run now, as 2 s of quiet would.
    func saveArchive() async throws {
        let model = model
        clock.advance(by: 3)
        archiveSleeper.fire()
        try await waitUntil("archive saved") { !model.archive.hasUnsavedChanges }
    }
}

@Suite("Restore after a restart and the archive's saving")
@MainActor
struct RestoreTests {
    @Test("Restore all after a quit reopens the sessions in order with group, user name and independent flag")
    func restoreAllAfterShutdown() async throws {
        try await withFileArchive { h, directory in
            let shop = try h.addGroup("Shop")
            let (a, _) = try await h.startPrompted("a")
            h.model.moveSession(a, to: .group(shop))
            #expect(h.model.rename(.session(a), to: "Night build"))
            let (b, _) = try await h.startPrompted("b")
            h.model.moveSession(b, to: .ungrouped)
            let c = try await h.newIndependent("Notes")
            try await h.waitSessionStart(c)
            h.route(c, .userPromptSubmit)
            h.route(c, .stop(lastAssistantMessage: "Printed."))
            let independentFolder = try #require(h.model.session(c)?.folder)
            let unprompted = try await h.newSession("unprompted")
            try await h.waitSessionStart(unprompted)
            #expect(h.model.mainScreen == .sessions)

            let model = try await h.restart()
            #expect(FileManager.default.fileExists(atPath: directory.appendingPathComponent("sessions.json").path))
            #expect(model.sessions.isEmpty)
            #expect(model.mainScreen == .history)
            #expect(model.restoreOffer.map(\.resumeSessionID) == [a, b, c])
            #expect(model.restoreOffer.map(\.outcome) == [.done, .done, .done])

            await model.restoreAll()
            let tokens = model.sessions.map(\.token)
            try #require(tokens.count == 3)
            #expect(model.restoreOffer == [])
            #expect(model.history == [])
            #expect(model.groupID(of: tokens[0]) == shop)
            #expect(model.userNames[tokens[0]] == "Night build")
            #expect(model.bucket(of: tokens[1]) == .ungrouped)
            #expect(model.session(tokens[2])?.isIndependent == true)
            #expect(model.userNames[tokens[2]] == "Notes")
            #expect(model.selectedToken == tokens[0])
            #expect(model.mainScreen == .sessions)
            try await h.waitStarts("a", count: 2)
            try await h.waitStarts("b", count: 2)
            #expect(try h.starts(in: "a").last == ["--resume", a] + h.settingsArgument(tokens[0]))
            #expect(try h.starts(in: "b").last == ["--resume", b] + h.settingsArgument(tokens[1]))
            try await waitUntil("independent restored") { StubClaude.starts(in: independentFolder).count == 2 }
            #expect(StubClaude.starts(in: independentFolder).last == ["--resume", c] + h.settingsArgument(tokens[2]))
        }
    }

    @Test("after a crash the last saved run is offered: /clear + prompt resumes the new id, a cleared row without a prompt is only in the history, a missing folder goes to the history")
    func restoreAfterCrash() async throws {
        try await withFileArchive { h, directory in
            let (a, _) = try await h.startPrompted("a")
            h.clock.advance(by: 1)
            h.route(a, .sessionEnd(reason: "clear"))
            h.route(a, .sessionStart(source: "clear"), sessionID: "cleared-id")
            h.route(a, .userPromptSubmit)
            let (b, _) = try await h.startPrompted("b")
            h.clock.advance(by: 1)
            h.route(b, .sessionEnd(reason: "clear"))
            h.route(b, .sessionStart(source: "clear"), sessionID: "cleared-unprompted")
            h.clock.advance(by: 1)
            let (gone, _) = try await h.startPrompted("gone")
            try await h.saveArchive()

            let crashed = h.model
            crashed.archive.freeze()
            h.archiveStore.close()
            crashed.shutdown()
            try await waitUntil("old processes ended") { crashed.liveCount == 0 }
            try FileManager.default.removeItem(at: try h.folder("gone"))
            h.archiveStore = FileSessionArchiveStore(directory: directory, timeZone: h.timeZone)
            let model = h.replaceModel()
            try await h.start()

            #expect(model.mainScreen == .history)
            #expect(model.restoreOffer.map(\.resumeSessionID) == ["cleared-id", gone])
            await model.restoreAll()
            let tokens = model.sessions.map(\.token)
            try #require(tokens.count == 1)
            #expect(model.restoreOffer == [])
            #expect(model.history.map(\.resumeSessionID) == [gone, b, a])
            try await h.waitStarts("a", count: 2)
            #expect(try h.starts(in: "a").last == ["--resume", "cleared-id"] + h.settingsArgument(tokens[0]))
            #expect(try h.starts(in: "b").count == 1)
            #expect(model.selectedToken == tokens[0])
        }
    }


    @Test("Select restores the chosen records and moves the rest to the history")
    func selectRestores() async throws {
        try await withHarness(live: true) { h in
            let first = h.record(in: try h.folder("a"), resumeID: "id-a", name: "A")
            let second = h.record(in: try h.folder("b"), resumeID: "id-b", name: "B")
            let third = h.record(in: try h.folder("c"), resumeID: "id-c", name: "C")
            let model = try await Self.restartWithOffer([first, second, third], h)

            model.openRestoreSelection()
            #expect(model.sheet == .restoreSelection)
            await model.confirmRestoreSelection([second.id])
            #expect(model.sheet == nil)
            #expect(model.sessions.count == 1)
            #expect(model.restoreOffer == [])
            #expect(Set(model.history.map(\.id)) == [first.id, third.id])
            try await h.waitStarts("b", count: 1)
            #expect(try h.starts(in: "b").last == ["--resume", "id-b"] + h.settingsArgument(model.sessions[0].token))
            #expect(try h.starts(in: "a") == [])
        }
    }

    @Test("Discard moves every offer record to the history, newest first")
    func discard() async throws {
        try await withHarness(live: true) { h in
            let older = h.record(in: try h.folder("a"), resumeID: "old", endedAt: h.clock.now.addingTimeInterval(-7200))
            let newer = h.record(in: try h.folder("b"), resumeID: "new", endedAt: h.clock.now.addingTimeInterval(-60))
            let model = try await Self.restartWithOffer([older, newer], h)
            model.discardOffer()
            #expect(model.restoreOffer == [])
            #expect(model.history.map(\.id) == [newer.id, older.id])
            #expect(model.sessions.isEmpty)
        }
    }

    @Test("a record whose id runs outside Stellwerk stays in the offer with the pid; the others restore")
    func restoreSkipsRunningElsewhere() async throws {
        try await withHarness(live: true) { h in
            let busy = h.record(in: try h.folder("a"), resumeID: "busy-id")
            let free = h.record(in: try h.folder("b"), resumeID: "free-id")
            let model = try await Self.restartWithOffer([busy, free], h)
            try h.writeAgents([(pid: 777, sessionID: "busy-id", status: "busy")])

            await model.restoreAll()
            #expect(model.sessions.count == 1)
            #expect(model.restoreOffer.map(\.id) == [busy.id])
            #expect(model.historyBlock(of: busy) == .runningElsewhere(pid: 777))
            #expect(model.history == [])
            try await h.waitStarts("b", count: 1)
            #expect(try h.starts(in: "a") == [])
        }
    }

    @Test("the history screen shows at start only with an offer")
    func historyScreenAtStart() async throws {
        try await withHarness(live: true) { h in
            #expect(h.model.mainScreen == .sessions)
            let model = try await Self.restartWithOffer([h.record(in: try h.folder("a"), resumeID: "x")], h)
            #expect(model.mainScreen == .history)
        }
    }

    @Test("history and restore actions wait for the login environment")
    func actionsWaitForEnvironment() async throws {
        let gate = EnvironmentGate(open: false)
        let h = try AppHarness(live: true, environmentGate: gate)
        let offered = h.record(in: try h.folder("a"), resumeID: "offered")
        let closed = h.record(in: try h.folder("b"), resumeID: "closed")
        let fresh = h.record(in: try h.folder("c"), resumeID: nil)
        h.archiveStore = TransientSessionArchiveStore(SessionArchive(history: [closed, fresh], currentRun: [offered]))
        let model = h.replaceModel()
        model.start()
        #expect(model.mainScreen == .history)
        #expect(!model.canStartSession)
        await model.resumeFromHistory(closed.id)
        model.startNewFromHistory(fresh.id)
        await model.restoreAll()
        model.openRestoreSelection()
        model.discardOffer()
        #expect(model.sessions.isEmpty)
        #expect(model.sheet == nil)
        #expect(model.restoreOffer.map(\.id) == [offered.id])
        #expect(model.history.map(\.id) == [closed.id, fresh.id])

        gate.open()
        try await waitUntil("login environment") { model.loginEnvironment != nil }
        await model.restoreAll()
        #expect(model.sessions.count == 1)
        #expect(model.restoreOffer == [])
        await h.tearDown()
    }

    // MARK: Saving

    @Test("under a change every 0.3 s the archive is saved 2 s after the first unsaved change")
    func savedWithinTwoSeconds() async throws {
        let store = RecordingArchiveStore()
        let clock = TestClock()
        let sleeper = ManualSleeper()
        let archive = SessionArchiveModel(store: store, clock: { clock.now }, sleep: sleeper.sleep)
        func change(_ step: Int) {
            archive.update { $0.history = [Self.record(step, endedAt: clock.now)] }
        }
        let start = clock.now
        change(0)
        try await waitUntil("first sleep") { sleeper.requests.count == 1 }
        #expect(sleeper.requests == [SessionArchiveModel.quietDelay])
        for step in 1...6 {
            clock.advance(by: 0.3)
            let before = sleeper.requests.count
            sleeper.fire()
            try await waitUntil("next sleep") { sleeper.requests.count > before }
            change(step)
            #expect(store.saveCount == 0)
        }
        clock.advance(by: 0.2)
        sleeper.fire()
        try await waitUntil("saved") { store.saveCount == 1 }
        #expect(abs(clock.now.timeIntervalSince(start) - 2) < 0.001)
        #expect(store.stored.history.map(\.name) == ["6"])
        #expect(!archive.hasUnsavedChanges)
    }

    @Test("a single change is saved 0.5 s later; flush saves at once")
    func quietSaveAndFlush() async throws {
        let store = RecordingArchiveStore()
        let clock = TestClock()
        let sleeper = ManualSleeper()
        let archive = SessionArchiveModel(store: store, clock: { clock.now }, sleep: sleeper.sleep)
        archive.update { $0.history = [Self.record(1, endedAt: clock.now)] }
        try await waitUntil("sleep") { sleeper.requests.count == 1 }
        clock.advance(by: 0.5)
        sleeper.fire()
        try await waitUntil("saved") { store.saveCount == 1 }

        archive.update { $0.history = [Self.record(2, endedAt: clock.now)] }
        archive.flush()
        #expect(store.saveCount == 2)
        #expect(store.stored.history.map(\.name) == ["2"])
    }

    @Test("no save after the shutdown flush, also not for the exits that follow")
    func frozenAfterShutdown() async throws {
        let store = RecordingArchiveStore()
        try await withHarness(live: true, archiveStore: store) { h in
            let (a, _) = try await h.startPrompted("a")
            h.model.shutdown()
            let saves = store.saveCount
            let stored = store.stored
            #expect(saves >= 1)
            #expect(stored.currentRun.map(\.id) == [a])
            #expect(stored.currentRun.first?.outcome == .done)
            try await h.waitEnded(a)
            #expect(h.model.archive.update { $0.history = [] } == nil)
            h.archiveSleeper.fire()
            h.model.archive.flush()
            #expect(store.saveCount == saves)
            #expect(store.stored == stored)
        }
    }

    // MARK: Helpers

    nonisolated static func record(_ step: Int, endedAt: Date) -> SessionRecord {
        SessionRecord(
            resumeSessionID: "id-\(step)", folder: "/tmp/p", name: "\(step)", outcome: .done,
            startedAt: endedAt, endedAt: endedAt
        )
    }

    /// A restart whose previous run left `records` open, so they become the restore offer.
    static func restartWithOffer(_ records: [SessionRecord], _ h: AppHarness) async throws -> AppModel {
        h.model.shutdown()
        h.archiveStore = TransientSessionArchiveStore(SessionArchive(currentRun: records))
        let model = h.replaceModel()
        try await h.start()
        return model
    }
}
