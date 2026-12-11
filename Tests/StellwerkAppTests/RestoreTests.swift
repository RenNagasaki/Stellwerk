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
    /// Lets the archive model's pending save run now, as 2 s of quiet would, once the open rows are written.
    func saveArchive() async throws {
        try await savedOpenRows()
        let model = model
        clock.advance(by: 3)
        archiveSleeper.fire()
        try await waitUntil("archive saved") { !model.archive.hasUnsavedChanges }
    }

    /// Waits until the archive holds the model's current open rows and view state, then returns the rows.
    @discardableResult
    func savedOpenRows() async throws -> [OpenSession] {
        let model = model
        try await waitUntil("open rows written") {
            let snapshot = model.openRowsSnapshot()
            return model.archive.archive.openRows == snapshot.rows && model.archive.archive.currentView == snapshot.view
        }
        return model.archive.archive.openRows
    }

    /// Waits until the archive holds the model's current view state, then returns it.
    @discardableResult
    func savedView() async throws -> RunView? {
        let model = model
        try await waitUntil("view written") { model.archive.archive.currentView == model.openRowsSnapshot().view }
        return model.archive.archive.currentView
    }

    /// A saved open row of a session in `projects/<folderName>`.
    func openRow(
        _ token: String,
        in folderName: String,
        resume: String?,
        outcome: SessionOutcome = .done,
        wasRunning: Bool,
        isPrompted: Bool,
        pausePending: Bool = false,
        limitResetsAt: Date? = nil,
        lastPid: Int32? = nil,
        groupID: GroupID? = nil,
        userName: String? = nil,
        claudeTitle: String? = nil,
        archivedSessionIDs: [String: String] = [:],
        baseline: ChangesBaseline? = nil
    ) throws -> OpenSession {
        let folder = ProjectPath.standardize(try self.folder(folderName).path)
        return OpenSession(
            token: token,
            record: SessionRecord(
                id: token, resumeSessionID: resume, folder: folder, workingRoot: folder, groupID: groupID,
                userName: userName, name: claudeTitle ?? folderName, lastActivity: .answer("Saved answer."),
                outcome: outcome, startedAt: clock.now.addingTimeInterval(-900),
                endedAt: clock.now.addingTimeInterval(-300), baseline: baseline
            ),
            lastPid: lastPid,
            wasRunning: wasRunning,
            isPrompted: isPrompted,
            pausePending: pausePending,
            limitInterrupted: limitResetsAt != nil,
            limitResetsAt: limitResetsAt,
            claudeTitle: claudeTitle,
            archivedSessionIDs: archivedSessionIDs,
            since: clock.now.addingTimeInterval(-1800)
        )
    }

    /// A new model on an archive whose previous run left `rows` and `view` open, started up to the restore.
    @discardableResult
    func restartWithOpenRows(
        _ rows: [OpenSession], view: RunView? = nil, history: [SessionRecord] = [], wait: Bool = true
    ) async throws -> AppModel {
        model.shutdown()
        archiveStore = TransientSessionArchiveStore(SessionArchive(history: history, openRows: rows, currentView: view))
        let model = replaceModel()
        if wait {
            try await start()
        } else {
            model.start()
        }
        return model
    }
}

/// The JSON of a version 1 file whose previous run left `currentRun` open, decoded as the store would.
func versionOneArchive(currentRun: [SessionRecord], history: [SessionRecord] = []) throws -> SessionArchive {
    let encoder = JSONEncoder()
    var object = try #require(
        JSONSerialization.jsonObject(with: encoder.encode(SessionArchive(history: history))) as? [String: Any]
    )
    object["version"] = 1
    object["currentRun"] = try JSONSerialization.jsonObject(with: encoder.encode(currentRun))
    return try JSONDecoder().decode(SessionArchive.self, from: JSONSerialization.data(withJSONObject: object))
}

/// The seven kinds of rows a quit or crash leaves, with what the restart must show again.
@MainActor
struct SevenRows {
    let tokens: [String]
    let running: String
    let unprompted: String
    let pausePending: String
    let limit: String
    let paused: String
    let endedPrompted: String
    let endedUnprompted: String
    let limitReset: Date
    let independentFolder: URL
    let shop: GroupID
    let names: [String: String]
    let groups: [String: GroupID?]
    let since: [String: Date]
    let selected: String?

    static func make(_ h: AppHarness) async throws -> SevenRows {
        let shop = try h.addGroup("Shop")
        let (running, _) = try await h.startPrompted("a")
        h.model.moveSession(running, to: .group(shop))
        #expect(h.model.rename(.session(running), to: "Night build"))
        h.clock.advance(by: 10)
        let unprompted = try await h.newIndependent("Notes")
        try await h.waitSessionStart(unprompted)
        let independentFolder = try #require(h.model.session(unprompted)?.folder)
        h.clock.advance(by: 10)
        let (pausePending, _) = try await h.startPrompted("c")
        h.route(pausePending, .userPromptSubmit)
        h.model.pause(pausePending)
        #expect(h.model.session(pausePending)?.pausePending == true)
        h.clock.advance(by: 10)
        let (limit, limitReset) = try await h.interruptedByLimit("d", resetIn: 3600)
        h.clock.advance(by: 10)
        let (paused, _) = try await h.startPrompted("e")
        try await h.pauseIdle(paused)
        h.clock.advance(by: 10)
        let (endedPrompted, endedPid) = try await h.startPrompted("f")
        h.setTitle(endedPrompted, "\u{2733} Write docs")
        h.exitCleanly(endedPid)
        try await h.waitEnded(endedPrompted)
        h.clock.advance(by: 10)
        let endedUnprompted = try await h.newSession("g")
        try await h.waitSessionStart(endedUnprompted)
        h.exitCleanly(try await h.waitStarted("g"))
        try await h.waitEnded(endedUnprompted)
        #expect(h.model.session(endedUnprompted)?.status == .ended)
        let tokens = [running, unprompted, pausePending, limit, paused, endedPrompted, endedUnprompted]
        #expect(h.model.sessions.map(\.token) == tokens)
        let model = h.model
        return SevenRows(
            tokens: tokens, running: running, unprompted: unprompted, pausePending: pausePending, limit: limit,
            paused: paused, endedPrompted: endedPrompted, endedUnprompted: endedUnprompted, limitReset: limitReset,
            independentFolder: independentFolder, shop: shop,
            names: Dictionary(uniqueKeysWithValues: model.sessions.map { ($0.token, model.displayName(of: $0)) }),
            groups: Dictionary(uniqueKeysWithValues: tokens.map { ($0, model.groupID(of: $0)) }),
            since: Dictionary(uniqueKeysWithValues: model.sessions.map { ($0.token, $0.startedAt) }),
            selected: model.selectedToken
        )
    }

    /// The restarted model shows the same rows, launched or dormant by their kind, without the history screen.
    func expectRestored(_ model: AppModel, _ h: AppHarness, runningResumeID: String) async throws {
        #expect(model.sessions.map(\.token) == tokens)
        #expect(model.mainScreen == .sessions)
        #expect(model.restoreOffer == [])
        #expect(Dictionary(uniqueKeysWithValues: model.sessions.map { ($0.token, model.displayName(of: $0)) }) == names)
        #expect(names[running] == "Night build")
        #expect(names[endedPrompted] == "Write docs")
        #expect(Dictionary(uniqueKeysWithValues: tokens.map { ($0, model.groupID(of: $0)) }) == groups)
        #expect(model.groupID(of: running) == shop)
        #expect(model.bucket(of: unprompted) == .independent)
        #expect(Dictionary(uniqueKeysWithValues: model.sessions.map { ($0.token, $0.startedAt) }) == since)
        #expect(model.selectedToken == selected)

        try await h.waitStarts("a", count: 2)
        #expect(try h.starts(in: "a").last == ["--resume", runningResumeID] + h.settingsArgument(running))
        try await waitUntil("independent relaunched") { StubClaude.starts(in: independentFolder).count == 2 }
        #expect(StubClaude.starts(in: independentFolder).last
            == ["--session-id", h.launchToken(of: unprompted)] + h.settingsArgument(unprompted))
        #expect(model.session(unprompted)?.isDormant == false)

        let dormant: [(String, String, SessionStatus, SessionController.ResumeAction)] = [
            (pausePending, "c", .paused, .resume),
            (paused, "e", .paused, .resume),
            (endedPrompted, "f", .ended, .resume),
            (endedUnprompted, "g", .ended, .restart),
        ]
        for (token, folder, status, action) in dormant {
            let session = try #require(model.session(token))
            #expect(session.isDormant, "\(folder)")
            #expect(session.status == status, "\(folder)")
            #expect(session.resumeAction == action, "\(folder)")
            #expect(session.terminalView == nil, "\(folder)")
            #expect(try h.starts(in: folder).count == 1, "\(folder)")
        }
        let limited = try #require(model.session(limit))
        #expect(limited.isDormant)
        #expect(limited.status == .limit(resetsAt: limitReset))
        #expect(model.canContinueNow(limit))
        #expect(try h.starts(in: "d").count == 1)
    }
}

@Suite("Restore after a restart and the archive's saving")
@MainActor
struct RestoreTests {
    @Test("after a quit the rows come back in order with groups, names and since: running ones launch, the rest are dormant")
    func restoreAfterQuit() async throws {
        try await withFileArchive { h, directory in
            let rows = try await SevenRows.make(h)
            let model = try await h.restart()
            #expect(FileManager.default.fileExists(atPath: directory.appendingPathComponent("sessions.json").path))
            try await rows.expectRestored(model, h, runningResumeID: rows.running)
            #expect(model.history == [])
        }
    }

    @Test("after a crash the last saved rows come back the same way; a /clear + prompt resumes the new id")
    func restoreAfterCrash() async throws {
        try await withFileArchive { h, directory in
            let rows = try await SevenRows.make(h)
            h.clock.advance(by: 1)
            h.clear(rows.running, newID: "cleared-id")
            h.route(rows.running, .userPromptSubmit)
            try await h.saveArchive()

            let crashed = h.model
            crashed.archive.freeze()
            h.archiveStore.close()
            crashed.shutdown()
            try await waitUntil("old processes ended") { crashed.liveCount == 0 }
            h.archiveStore = FileSessionArchiveStore(directory: directory, timeZone: h.timeZone)
            let model = h.replaceModel()
            try await h.start()

            try await rows.expectRestored(model, h, runningResumeID: "cleared-id")
            #expect(model.history.map(\.resumeSessionID) == [rows.running])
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
        h.archiveStore = TransientSessionArchiveStore(
            try versionOneArchive(currentRun: [offered], history: [closed, fresh])
        )
        let model = h.replaceModel()
        model.start()
        #expect(model.mainScreen == .history)
        #expect(!model.isRestoring)
        #expect(model.isLoading)
        #expect(!model.showsStartScreen)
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
            #expect(stored.openRows.map(\.token) == [a])
            #expect(stored.openRows.first?.record.outcome == .done)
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

    /// A restart on a version 1 file whose previous run left `records` open, so they become the restore offer.
    static func restartWithOffer(_ records: [SessionRecord], _ h: AppHarness) async throws -> AppModel {
        h.model.shutdown()
        h.archiveStore = TransientSessionArchiveStore(try versionOneArchive(currentRun: records))
        let model = h.replaceModel()
        try await h.start()
        return model
    }
}
