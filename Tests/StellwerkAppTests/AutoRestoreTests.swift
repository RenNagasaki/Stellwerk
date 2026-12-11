import Darwin
import Foundation
@testable import Stellwerk
import StellwerkCore
import Testing

extension AppHarness {
    /// A hook of a subagent of the session's current launch.
    func routeSubagent(_ token: String, _ kind: HookEvent.Kind, agentID: String, agentType: String) {
        let id = model.session(token)?.tracker?.currentSessionID ?? token
        let event = HookEvent(
            sessionID: id, cwd: nil, permissionMode: nil, kind: kind, toolUseID: nil, agentID: agentID,
            agentType: agentType
        )
        model.deliver(RoutedMessage(
            token: launchToken(of: token), input: .hook(event, Stamp(nanoseconds: clock_gettime_nsec_np(CLOCK_UPTIME_RAW)))
        ))
    }

    func baseline(_ snapshotID: String, in folderName: String) throws -> ChangesBaseline {
        let folder = ProjectPath.standardize(try folder(folderName).path)
        return ChangesBaseline(snapshotID: snapshotID, tree: String(repeating: "a", count: 40), workingRoot: folder)
    }
}

@Suite("Automatic restore: dormant rows, leftovers, view state, saving and the quit check")
@MainActor
struct AutoRestoreTests {
    private static let english = Bundle(
        url: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Support/en.lproj", isDirectory: true)
    )!

    private var continueArguments: [String] {
        ["--", L10n.string("resume.continuePrompt")]
    }

    // MARK: Quit and crash during the restore

    @Test("a quit and a crash before the login environment loaded keep every row and its snapshot folder")
    func quitAndCrashDuringRestore() async throws {
        let gate = EnvironmentGate(open: false)
        let h = try AppHarness(live: true, environmentGate: gate)
        do {
            let snapshots = h.snapshotsRoot
            for name in ["snap-a", "orphan"] {
                try FileManager.default.createDirectory(
                    at: snapshots.appendingPathComponent(name), withIntermediateDirectories: true
                )
            }
            let baseline = try h.baseline("snap-a", in: "a")
            let rows = [
                try h.openRow("row-a", in: "a", resume: "id-a", wasRunning: true, isPrompted: true, baseline: baseline),
                try h.openRow("row-b", in: "b", resume: nil, outcome: .paused, wasRunning: false, isPrompted: false),
            ]
            let view = RunView(selectedToken: "row-b", page: 0)
            let store = RecordingArchiveStore(SessionArchive(openRows: rows, currentView: view))
            h.archiveStore = store
            let quitting = h.replaceModel()
            quitting.start()
            #expect(quitting.isRestoring)
            try await waitUntil("orphan pruned at start") {
                !FileManager.default.fileExists(atPath: snapshots.appendingPathComponent("orphan").path)
            }
            #expect(FileManager.default.fileExists(atPath: snapshots.appendingPathComponent("snap-a").path))
            quitting.shutdown()
            #expect(store.stored.pendingRestore == PendingRestore(rows: rows, view: view))
            #expect(store.stored.openRows == [])

            let crashing = h.replaceModel()
            crashing.start()
            #expect(crashing.isRestoring)
            #expect(!crashing.archive.hasUnsavedChanges)
            crashing.archive.freeze()
            #expect(store.stored.pendingRestore == PendingRestore(rows: rows, view: view))
            #expect(FileManager.default.fileExists(atPath: snapshots.appendingPathComponent("snap-a").path))

            let model = h.replaceModel()
            gate.open()
            try await h.start()
            #expect(model.sessions.map(\.token) == ["row-a", "row-b"])
            #expect(model.session("row-a")?.baseline == baseline)
            #expect(model.selectedToken == "row-b")
            try await h.waitStarts("a", count: 1)
            #expect(try h.starts(in: "a").last == ["--resume", "id-a"] + h.settingsArgument("row-a"))
            #expect(model.archive.archive.pendingRestore == nil)
            #expect(model.archive.archive.openRows.map(\.token) == ["row-a", "row-b"])
        } catch {
            await h.tearDown()
            throw error
        }
        await h.tearDown()
    }

    @Test("while restoring (environment loaded, re-check pending) no start, history or offer action runs and no start screen shows")
    func actionsWaitForTheRestore() async throws {
        try await withHarness(live: true) { h in
            let closed = h.record(in: try h.folder("h"), resumeID: "closed")
            let fresh = h.record(in: try h.folder("n"), resumeID: nil)
            let offered = h.record(in: try h.folder("o"), resumeID: "offered")
            var archive = try versionOneArchive(currentRun: [offered], history: [closed, fresh])
            archive.openRows = [
                try h.openRow("row-a", in: "a", resume: "id-a", wasRunning: true, isPrompted: true, lastPid: 4242),
            ]
            try h.writeAgents([(pid: 4242, sessionID: "id-a", status: "busy")])
            h.model.shutdown()
            h.archiveStore = TransientSessionArchiveStore(archive)
            let model = h.replaceModel()
            model.start()
            try await waitUntil("re-check of the exiting process") { h.restoreSleeper.waiting == 1 }
            #expect(h.restoreSleeper.requests == [AppModel.exitingProcessRecheck])
            #expect(model.loginEnvironment != nil)
            #expect(model.isRestoring)
            #expect(model.isLoading)
            #expect(!model.showsStartScreen)
            #expect(model.mainScreen == .sessions)
            #expect(!model.canStartSession)
            #expect(!model.canOpenStartCommands)
            #expect(model.historyActions(of: closed) == HistoryActions(block: nil, canResume: false, canStartNew: false))
            await model.resumeFromHistory(closed.id)
            model.startNewFromHistory(fresh.id)
            await model.restoreAll()
            model.openRestoreSelection()
            model.discardOffer()
            model.openNewProject()
            model.openIndependent()
            #expect(model.sessions.isEmpty)
            #expect(model.sheet == nil)
            #expect(model.restoreOffer.map(\.id) == [offered.id])
            #expect(model.history.map(\.id) == [closed.id, fresh.id])

            try h.writeAgents([(pid: Int32, sessionID: String, status: String)]())
            h.restoreSleeper.fire()
            try await waitUntil("restored") { !model.isRestoring }
            #expect(model.sessions.map(\.token) == ["row-a"])
            #expect(model.mainScreen == .sessions)
            #expect(model.canStartSession)
            #expect(model.restoreOffer.map(\.id) == [offered.id])
            try await h.waitStarts("a", count: 1)
            #expect(try h.starts(in: "a").last == ["--resume", "id-a"] + h.settingsArgument("row-a"))
        }
    }

    // MARK: Leftovers

    @Test("running elsewhere goes to the offer unstarted (an exiting pid only if it still runs after 2 s); a gone folder goes to the history or disappears")
    func leftovers() async throws {
        try await withHarness(live: true) { h in
            let gone = try h.folder("gone")
            let goneUnprompted = try h.folder("gone2")
            let rows = [
                try h.openRow("busy", in: "busy", resume: "id-busy", wasRunning: true, isPrompted: true),
                try h.openRow("exiting", in: "exiting", resume: "id-exiting", wasRunning: true, isPrompted: true,
                              lastPid: 501),
                try h.openRow("gone", in: "gone", resume: "id-gone", wasRunning: true, isPrompted: true),
                try h.openRow("gone2", in: "gone2", resume: nil, wasRunning: false, isPrompted: false),
                try h.openRow("free", in: "free", resume: "id-free", wasRunning: true, isPrompted: true),
            ]
            try FileManager.default.removeItem(at: gone)
            try FileManager.default.removeItem(at: goneUnprompted)
            try h.writeAgents([
                (pid: 777, sessionID: "id-busy", status: "busy"), (pid: 501, sessionID: "id-exiting", status: "busy"),
            ])
            let model = try await h.restartWithOpenRows(rows, view: RunView(selectedToken: "busy"), wait: false)
            try await waitUntil("re-check") { h.restoreSleeper.waiting == 1 }
            h.restoreSleeper.fire()
            try await waitUntil("restored") { !model.isRestoring }

            #expect(model.sessions.map(\.token) == ["free"])
            #expect(model.selectedToken == "free")
            #expect(model.mainScreen == .sessions)
            #expect(model.restoreOffer.map(\.id) == ["busy", "exiting"])
            #expect(model.historyBlock(of: model.restoreOffer[0]) == .runningElsewhere(pid: 777))
            #expect(model.historyBlock(of: model.restoreOffer[1]) == .runningElsewhere(pid: 501))
            #expect(model.history.map(\.id) == ["gone"])
            #expect(model.history.first?.resumeSessionID == "id-gone")
            #expect(try h.starts(in: "busy") == [])
            #expect(try h.starts(in: "exiting") == [])
            try await h.waitStarts("free", count: 1)
            #expect(model.archive.archive.openRows.map(\.token) == ["free"])
        }
    }

    @Test("nothing restored and an offer left: the history screen shows")
    func nothingRestoredShowsTheOffer() async throws {
        try await withHarness(live: true) { h in
            try h.writeAgents([(pid: 777, sessionID: "id-busy", status: "busy")])
            let model = try await h.restartWithOpenRows([
                try h.openRow("busy", in: "busy", resume: "id-busy", wasRunning: true, isPrompted: true),
            ])
            #expect(model.sessions.isEmpty)
            #expect(model.selectedToken == nil)
            #expect(model.mainScreen == .history)
            #expect(model.restoreOffer.map(\.id) == ["busy"])
        }
    }

    // MARK: Dormant rows

    @Test("Resume of a dormant paused row launches --resume <id> with the saved baseline")
    func dormantResume() async throws {
        try await withHarness(live: true) { h in
            let baseline = try h.baseline("snap-p", in: "p")
            let model = try await h.restartWithOpenRows([
                try h.openRow("row-p", in: "p", resume: "id-p", outcome: .paused, wasRunning: false, isPrompted: true,
                              baseline: baseline),
            ])
            let session = try #require(model.session("row-p"))
            #expect(session.isDormant)
            #expect(session.status == .paused)
            #expect(session.resumeAction == .resume)
            #expect(try h.starts(in: "p") == [])

            model.resume("row-p")
            try await h.waitStarts("p", count: 1)
            #expect(try h.starts(in: "p").last == ["--resume", "id-p"] + h.settingsArgument("row-p"))
            #expect(!session.isDormant)
            #expect(session.baseline == baseline)
            try await h.waitSessionStart("row-p")
            #expect(session.tracker?.currentSessionID == "id-p")
        }
    }

    @Test("Restart of a dormant unprompted ended row launches --session-id with a new id")
    func dormantRestart() async throws {
        try await withHarness(live: true) { h in
            let model = try await h.restartWithOpenRows([
                try h.openRow("row-u", in: "u", resume: nil, wasRunning: false, isPrompted: false),
            ])
            let session = try #require(model.session("row-u"))
            #expect(session.status == .ended)
            #expect(session.resumeAction == .restart)
            let dormantLaunch = session.launchToken
            model.resume("row-u")
            try await h.waitStarts("u", count: 1)
            let launch = h.launchToken(of: "row-u")
            #expect(launch != "row-u")
            #expect(launch != dormantLaunch)
            #expect(try h.starts(in: "u").last == ["--session-id", launch] + h.settingsArgument("row-u"))
        }
    }

    @Test("Continue now of a dormant limit row launches --resume <id> with the continue prompt")
    func dormantContinueNow() async throws {
        try await withHarness(live: true) { h in
            let reset = h.clock.now.addingTimeInterval(3600)
            let model = try await h.restartWithOpenRows([
                try h.openRow("row-l", in: "l", resume: "id-l", outcome: .limit, wasRunning: true, isPrompted: true,
                              limitResetsAt: reset),
            ])
            #expect(model.session("row-l")?.status == .limit(resetsAt: reset))
            #expect(model.limitNotice(of: "row-l")?.canContinueNow == true)
            model.continueNow("row-l")
            try await h.waitStarts("l", count: 1)
            #expect(try h.starts(in: "l").last
                == ["--resume", "id-l"] + h.settingsArgument("row-l") + continueArguments)
        }
    }

    @Test("auto resume starts a dormant limit row 60 s after its reset with the continue prompt, not before")
    func dormantAutoResume() async throws {
        try await withHarness(live: true) { h in
            h.enableAutoResume()
            let reset = h.clock.now.addingTimeInterval(3600)
            let model = try await h.restartWithOpenRows([
                try h.openRow("row-l", in: "l", resume: "id-l", outcome: .limit, wasRunning: true, isPrompted: true,
                              limitResetsAt: reset),
            ])
            #expect(model.summary(of: try #require(model.session("row-l"))).autoResumeAt == reset.addingTimeInterval(60))
            try await waitUntil("limit tick") { h.attentionSleeper.waiting == 1 }
            h.clock.advance(by: 3659)
            h.attentionSleeper.fire()
            try await waitUntil("second tick") { h.attentionSleeper.waiting == 1 && h.attentionSleeper.requests.count == 2 }
            #expect(try h.starts(in: "l") == [])

            h.clock.advance(by: 1)
            h.attentionSleeper.fire()
            try await h.waitStarts("l", count: 1)
            #expect(try h.starts(in: "l").last
                == ["--resume", "id-l"] + h.settingsArgument("row-l") + continueArguments)
            #expect(model.attention.lastAutoResumeReset == ["row-l": reset])
        }
    }

    @Test("a dormant row whose id runs elsewhere does not launch on Resume; the placeholder names the pid")
    func dormantRunningElsewhere() async throws {
        try await withHarness(live: true) { h in
            let model = try await h.restartWithOpenRows([
                try h.openRow("row-e", in: "e", resume: "id-e", wasRunning: false, isPrompted: true),
            ])
            try h.writeAgents([(pid: 888, sessionID: "id-e", status: "busy")])
            model.resume("row-e")
            try await waitUntil("checked") { model.runningElsewhere["row-e"] == 888 }
            let session = try #require(model.session("row-e"))
            #expect(session.isDormant)
            #expect(try h.starts(in: "e") == [])
            L10n.$bundle.withValue(Self.english) {
                #expect(DormantPlaceholder.of(session, in: model)?.runningElsewhere == "Runs in another process (pid 888)")
            }

            try h.writeAgents([(pid: Int32, sessionID: String, status: String)]())
            model.resume("row-e")
            try await h.waitStarts("e", count: 1)
            #expect(model.runningElsewhere["row-e"] == nil)
        }
    }

    @Test("closing a dormant row records its resume id, outcome, last activity and conversation start")
    func closeDormantRow() async throws {
        try await withHarness(live: true) { h in
            let shop = try h.addGroup("Shop")
            let row = try h.openRow("row-d", in: "d", resume: "id-d", outcome: .stopped, wasRunning: false,
                                    isPrompted: true, groupID: shop, userName: "Night build")
            let model = try await h.restartWithOpenRows([row])
            h.clock.advance(by: 30)
            model.close("row-d")
            let folder = ProjectPath.standardize(try h.folder("d").path)
            #expect(model.history == [SessionRecord(
                id: "row-d", resumeSessionID: "id-d", folder: folder, workingRoot: folder, groupID: shop,
                userName: "Night build", name: "Night build", lastActivity: .answer("Saved answer."), outcome: .stopped,
                startedAt: row.record.startedAt, endedAt: h.clock.now
            )])
            #expect(model.archive.archive.openRows == [])
        }
    }

    @Test("an in-terminal /resume after a restore takes the clear record out of the history")
    func inTerminalResumeAfterRestore() async throws {
        try await withHarness(live: true) { h in
            let (a, _) = try await h.startPrompted("a")
            h.clear(a, newID: "after-clear")
            h.route(a, .userPromptSubmit)
            #expect(h.model.history.map(\.resumeSessionID) == [a])
            let model = try await h.restart()
            try await h.waitStarts("a", count: 2)
            #expect(try h.starts(in: "a").last == ["--resume", "after-clear"] + h.settingsArgument(a))
            try await h.waitSessionStart(a)
            #expect(model.history.map(\.resumeSessionID) == [a])

            h.route(a, .sessionEnd(reason: "resume"))
            h.route(a, .sessionStart(source: "resume"), sessionID: a)
            #expect(model.history == [])
        }
    }

    @Test("dormant rows show their badge and a placeholder with the action, never the launch problem area")
    func dormantPresentation() async throws {
        try await withHarness(live: true) { h in
            let model = try await h.restartWithOpenRows([
                try h.openRow("paused", in: "p", resume: "id-p", outcome: .paused, wasRunning: false, isPrompted: true),
                try h.openRow("ended", in: "u", resume: nil, wasRunning: false, isPrompted: false),
                try h.openRow("limit", in: "l", resume: "id-l", outcome: .limit, wasRunning: true, isPrompted: true,
                              limitResetsAt: h.clock.now.addingTimeInterval(600)),
            ])
            let paused = try #require(model.session("paused"))
            let ended = try #require(model.session("ended"))
            let limit = try #require(model.session("limit"))
            L10n.$bundle.withValue(Self.english) {
                #expect(TerminalArea.of(paused, in: model) == .dormant(DormantPlaceholder(
                    message: "This session is paused.", hint: "Resume continues its conversation.", action: .resume,
                    runningElsewhere: nil
                )))
                #expect(TerminalArea.of(ended, in: model) == .dormant(DormantPlaceholder(
                    message: "This session has ended.", hint: "Restart starts a new conversation in its folder.",
                    action: .restart, runningElsewhere: nil
                )))
                #expect(TerminalArea.of(limit, in: model) == .dormant(DormantPlaceholder(
                    message: "The usage limit cut this session's turn short.",
                    hint: "Continue Now picks the turn up again.", action: .continueNow, runningElsewhere: nil
                )))
                #expect(StatusPresentation.shortLabel(model.summary(of: paused)) == "Paused")
            }
            for session in [paused, ended, limit] {
                #expect(session.showsStatusBadge)
                #expect(session.launchProblem == nil)
                #expect(session.terminalView == nil)
            }
            model.select("paused")
            #expect(!model.canFocusTerminal)
        }
    }

    @Test("dormant rows are left out of the sidebar history, also a history record of the same conversation")
    func dormantRowsNotInSidebarHistory() async throws {
        try await withHarness(live: true) { h in
            let same = h.record(in: try h.folder("d"), resumeID: "id-d", endedAt: h.clock.now.addingTimeInterval(-60))
            let other = h.record(in: try h.folder("o"), resumeID: "id-o", endedAt: h.clock.now.addingTimeInterval(-120))
            let model = try await h.restartWithOpenRows(
                [try h.openRow("row-d", in: "d", resume: "id-d", wasRunning: false, isPrompted: true)],
                history: [same, other]
            )
            #expect(model.session("row-d")?.isDormant == true)
            #expect(model.sidebarHistory.map(\.id) == [other.id])
            #expect(model.sections.flatMap(\.history).map(\.id) == [other.id])
        }
    }

    // MARK: Launch tokens

    @Test("a restored first launch uses a fresh launch token; a message with the old token is ignored")
    func freshLaunchToken() async throws {
        try await withHarness(live: true) { h in
            let model = try await h.restartWithOpenRows([
                try h.openRow("row-r", in: "r", resume: "id-r", wasRunning: true, isPrompted: true),
                try h.openRow("row-d", in: "d", resume: "id-d", wasRunning: false, isPrompted: true),
            ])
            let launch = h.launchToken(of: "row-r")
            let dormantLaunch = h.launchToken(of: "row-d")
            #expect(launch != "row-r")
            #expect(dormantLaunch != "row-d")
            #expect(model.launchIndex == [launch: "row-r", dormantLaunch: "row-d"])
            try await h.waitSessionStart("row-r")
            #expect(model.session("row-r")?.status == .done)

            let event = HookEvent(sessionID: "id-r", cwd: nil, permissionMode: nil, kind: .userPromptSubmit, toolUseID: nil)
            let stamp = Stamp(nanoseconds: clock_gettime_nsec_np(CLOCK_UPTIME_RAW))
            model.deliver(RoutedMessage(token: "row-r", input: .hook(event, stamp)))
            #expect(model.session("row-r")?.status == .done)
            model.deliver(RoutedMessage(token: launch, input: .hook(event, stamp)))
            #expect(model.session("row-r")?.status == .running)
        }
    }

    // MARK: View state

    @Test("added and closed columns, the all open layout, the page, the sticky pane and the selection come back")
    func sideBySideComesBack() async throws {
        try await withHarness(live: true) { h in
            let (a, _) = try await h.startPrompted("a")
            let (b, _) = try await h.startPrompted("b")
            let (c, _) = try await h.startPrompted("c")
            let (d, _) = try await h.startPrompted("d")
            h.model.setArrangement(.sideBySide)
            h.model.split.editLayout { $0.columns = 1 }
            h.model.closeColumn(b)
            h.model.insertColumn(d, after: a)
            h.model.select(c)
            #expect(h.model.splitTokens == [a, d, c])
            #expect(h.model.split.page == 1)
            #expect(h.model.selectedToken == c)
            let columns = h.model.split.columns
            let allOpen = h.model.split.allOpenLayout
            let sticky = h.model.split.stickyToken
            #expect(sticky == c)
            try await h.savedView()

            let model = try await h.restart()
            #expect(model.split.columns == columns)
            #expect(model.split.allOpenLayout == allOpen)
            #expect(model.split.page == 1)
            #expect(model.split.stickyToken == sticky)
            #expect(model.selectedToken == c)
            #expect(model.splitTokens == [a, d, c])
            #expect(model.workspace.state.arrangement == .sideBySide)
        }
    }

    @Test("the temporary layout comes back; a selection and columns of rows not restored fall back")
    func temporaryLayoutAndSelectionFallback() async throws {
        try await withHarness(live: true) { h in
            let temporary = SavedLayout(name: "", source: .ungrouped, columns: 3, rows: 1, equalWidths: false)
            let view = RunView(
                selectedToken: "gone",
                columns: SplitColumns(
                    added: [AddedColumn(token: "gone", after: "row-a"), AddedColumn(token: "row-b", after: "gone")],
                    closed: ["gone", "row-a"]
                ),
                temporaryLayout: temporary,
                page: 0,
                stickyToken: "gone"
            )
            let rows = [
                try h.openRow("row-a", in: "a", resume: "id-a", wasRunning: false, isPrompted: true),
                try h.openRow("gone", in: "gone", resume: nil, wasRunning: false, isPrompted: false),
                try h.openRow("row-b", in: "b", resume: "id-b", wasRunning: false, isPrompted: true),
            ]
            try FileManager.default.removeItem(at: try h.folder("gone"))
            let model = try await h.restartWithOpenRows(rows, view: view)
            #expect(model.sessions.map(\.token) == ["row-a", "row-b"])
            #expect(model.selectedToken == "row-a")
            #expect(model.split.temporaryLayout == temporary)
            #expect(model.split.columns == SplitColumns(added: [AddedColumn(token: "row-b", after: "row-a")], closed: ["row-a"]))
            #expect(model.split.stickyToken == nil)
        }
    }

    // MARK: Saving

    @Test("every saved field reaches the stored archive within the debounce without a status event; a status line refresh saves nothing")
    func savedPerChange() async throws {
        let store = RecordingArchiveStore()
        try await withHarness(live: true, archiveStore: store) { h in
            let shop = try h.addGroup("Shop")
            let (a, _) = try await h.startPrompted("a")
            let (b, _) = try await h.startPrompted("b")
            try await h.saveArchive()
            @MainActor func persisted(_ what: String, _ check: (SessionArchive) -> Bool) async throws {
                try await h.saveArchive()
                #expect(check(store.stored), "\(what)")
            }

            h.model.moveTab(b, by: -1)
            try await persisted("order") { $0.openRows.map(\.token) == [b, a] }
            h.model.moveSession(a, to: .group(shop))
            try await persisted("membership") { $0.openRows.last?.record.groupID == shop }
            #expect(h.model.rename(.session(a), to: "Night build"))
            try await persisted("user name") { $0.openRows.last?.record.userName == "Night build" }
            h.setTitle(b, "\u{2733} Fix login")
            try await persisted("title") { $0.openRows.first?.claudeTitle == "Fix login" }
            h.model.setAutoResume(b, enabled: false)
            try await persisted("opt-out") { $0.openRows.first?.autoResumeOptedOut == true }
            h.model.setArrangement(.sideBySide)
            h.model.closeColumn(a)
            try await persisted("columns") { $0.currentView?.columns.closed == [a] }
            h.model.split.editLayout { $0.columns = 1 }
            try await persisted("layout") { $0.currentView?.allOpenLayout?.columns == 1 }
            h.model.insertColumn(a, after: b)
            h.model.split.show(page: 1)
            try await persisted("page") { $0.currentView?.page == 1 }
            h.model.split.focus(a, shown: h.model.splitTokens)
            h.model.select(b)
            try await persisted("selection and sticky") {
                $0.currentView?.selectedToken == b && $0.currentView?.stickyToken == b
            }
            h.model.showSideBySide(.group(shop))
            try await persisted("temporary layout") { $0.currentView?.temporaryLayout?.source == .group(shop) }

            let saves = store.saveCount
            let writes = h.model.openRowsWrites
            try h.routeTranscript(a, "/tmp/none.jsonl", contextUsed: 12)
            try await waitUntil("snapshot taken after the status line") { h.model.openRowsWrites > writes }
            #expect(!h.model.archive.hasUnsavedChanges)
            h.archiveSleeper.fire()
            #expect(store.saveCount == saves)
        }
    }

    @Test("an auto resume opt-out comes back with its row after a restart")
    func optOutComesBack() async throws {
        try await withFileArchive { h, _ in
            let (a, _) = try await h.startPrompted("a")
            let (b, _) = try await h.startPrompted("b")
            h.model.setAutoResume(b, enabled: false)
            let model = try await h.restart()
            #expect(model.sessions.map(\.token) == [a, b])
            #expect(model.attention.optedOut == [b])
        }
    }

    // MARK: Quit check

    @Test("working counts running rows and rows with a running subagent; internal agents, idle, waiting, paused, ended and dormant rows do not")
    func workingCount() async throws {
        try await withHarness(live: true) { h in
            let (running, _) = try await h.startPrompted("a")
            h.route(running, .userPromptSubmit)
            let (subagent, _) = try await h.startPrompted("b")
            h.routeSubagent(subagent, .subagentStart, agentID: "agent-1", agentType: "general-purpose")
            let (internalAgent, _) = try await h.startPrompted("c")
            h.routeSubagent(internalAgent, .subagentStart, agentID: "agent-2", agentType: "")
            let (waiting, _) = try await h.startPrompted("d")
            h.route(waiting, .userPromptSubmit)
            h.route(waiting, .preToolUse(tool: "Bash"), toolUseID: "t1")
            h.route(waiting, .permissionRequest(tool: "Bash"), toolUseID: "t1")
            #expect(h.model.session(waiting)?.status == .waiting(.permission(tool: "Bash")))
            let (paused, _) = try await h.startPrompted("e")
            try await h.pauseIdle(paused)
            let (ended, pid) = try await h.startPrompted("f")
            h.exitCleanly(pid)
            try await h.waitEnded(ended)
            #expect(h.model.workingCount == 2)

            h.routeSubagent(subagent, .subagentStop, agentID: "agent-1", agentType: "general-purpose")
            #expect(h.model.workingCount == 1)
            h.route(running, .stop(lastAssistantMessage: "Done."))
            #expect(h.model.workingCount == 0)
            #expect(QuitAlert.texts(working: h.model.workingCount) == nil)

            let model = try await h.restartWithOpenRows([
                try h.openRow("dormant", in: "g", resume: "id-g", wasRunning: false, isPrompted: true),
            ])
            #expect(model.session("dormant")?.isDormant == true)
            #expect(model.workingCount == 0)
        }
    }
}
