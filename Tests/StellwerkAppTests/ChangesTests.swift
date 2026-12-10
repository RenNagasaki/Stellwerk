import Foundation
@testable import Stellwerk
import StellwerkCore
import Testing

extension AppHarness {
    /// Starts a project session in `projects/<name>` and waits until its folder is located and, in a repo, its
    /// baseline is taken or failed.
    @discardableResult
    func startLocated(_ name: String) async throws -> String {
        let token = try await newSession(name)
        let model = model
        try await waitUntil("\(name) located") {
            guard let session = model.session(token), let located = session.gitLocation else { return false }
            guard case .repo = located else { return true }
            return session.baseline != nil || session.baselineFailed
        }
        return token
    }

    /// Waits until no changes computation runs or waits for the session.
    func waitChangesIdle(_ token: String) async throws {
        let changes = model.changes!
        try await waitUntil("changes of \(token) idle") { !changes.isUpdating(token) }
    }
}

/// The fake git runner's totals for every diff.
private let fakeTotals = DiffTotals(files: [FileChange(path: "Sources/App.swift", change: .modified, added: 3, deleted: 1)])

@Suite("Changes view with a fake or a real git")
@MainActor
struct ChangesTests {
    @Test("a stub turn that writes a file shows in the header totals; the close record keeps working root and baseline")
    func headerTotalsAfterStubWrite() async throws {
        try await withHarness(live: true, gitRunner: SpawnCommandRunner()) { h in
            let folder = try h.folder("repo")
            let repo = try TestRepo(folder, files: ["README.md": "hello\n"])
            try "UserPromptSubmit PreToolUse WriteFile PostToolUse Stop"
                .write(to: folder.appendingPathComponent(StubClaude.eventsFileName), atomically: true, encoding: .utf8)
            let token = try await h.newSession("repo")
            let session = try #require(h.model.session(token))
            try await waitUntil("stub turn ended") { session.tracker?.lastAnswer == "14 files generated, build green" }
            let baseline = try #require(session.baseline)
            #expect(baseline.workingRoot == ProjectPath.standardize(folder.path))

            try await waitUntil("debounce waits") { h.changesSleeper.waiting == 1 }
            h.changesSleeper.fire()
            let written = DiffTotals(files: [FileChange(path: StubClaude.writtenFileName, change: .added, added: 3, deleted: 0)])
            try await waitUntil("header totals") { h.model.changes.headerTotals(token) == written }
            #expect(h.model.changes.outcome(token, base: .sessionStart) == .totals(written))

            h.model.close(token)
            let record = try #require(h.model.history.first)
            #expect(record.workingRoot == ProjectPath.standardize(folder.path))
            #expect(record.baseline == baseline)
            #expect(FileManager.default.fileExists(atPath: h.snapshotsRoot.appendingPathComponent(baseline.snapshotID).path))
            #expect(try repo.git(["status", "--porcelain"]) == "?? \(StubClaude.writtenFileName)")
        }
    }

    @Test("three write triggers within 3 s run one computation; a read tool triggers none")
    func debounce() async throws {
        let git = FakeGitRunner()
        try await withHarness(gitRunner: git) { h in
            git.addRepo(try h.folder("a"))
            let token = try await h.startLocated("a")
            try await waitUntil("first totals") { h.model.changes.headerTotals(token) == fakeTotals }
            try await h.waitChangesIdle(token)
            #expect(git.totalsCount == 1)

            h.route(token, .postToolUse(tool: "Read"))
            #expect(h.changesSleeper.requests.isEmpty)
            h.route(token, .postToolUse(tool: "Edit"))
            h.route(token, .postToolUseFailure(tool: "Bash", error: "exit 1", isInterrupt: false))
            h.route(token, .stop(lastAssistantMessage: "Done."))
            try await waitUntil("one debounce waits") {
                h.changesSleeper.waiting == 1 && h.changesSleeper.requests.count == 3
            }
            #expect(h.changesSleeper.requests == [ChangesService.debounce, ChangesService.debounce, ChangesService.debounce])
            #expect(git.totalsCount == 1)

            h.changesSleeper.fire()
            try await waitUntil("one refresh") { git.totalsCount == 2 }
            try await h.waitChangesIdle(token)
            #expect(git.totalsCount == 2)
            #expect(h.changesSleeper.waiting == 0)
        }
    }

    @Test("a triggered session off screen stays stale until it is shown")
    func offScreenStale() async throws {
        let git = FakeGitRunner()
        try await withHarness(gitRunner: git) { h in
            let folderA = try h.folder("a")
            git.addRepo(folderA)
            git.addRepo(try h.folder("b"))
            let a = try await h.startLocated("a")
            try await h.waitChangesIdle(a)
            let b = try await h.startLocated("b")
            try await h.waitChangesIdle(b)
            #expect(h.model.sessionsOnScreen == [b])
            let diffsOfA = { git.diffs.filter { $0.folder == ProjectPath.standardize(folderA.path) }.count }
            let before = diffsOfA()

            h.route(a, .postToolUse(tool: "Write"))
            try await waitUntil("debounce waits") { h.changesSleeper.waiting == 1 }
            h.changesSleeper.fire()
            try await waitUntil("a stale") { h.model.changes.stale.contains(a) }
            #expect(diffsOfA() == before)

            h.model.select(a)
            try await waitUntil("a refreshed once shown") { diffsOfA() == before + 1 && !h.model.changes.stale.contains(a) }
        }
    }

    @Test("a session without signals refreshes each time it comes on screen; one with signals only when stale")
    func noSignalsRefreshWhenShown() async throws {
        let git = FakeGitRunner()
        try await withHarness(gitRunner: git) { h in
            let quietFolder = try h.folder("quiet")
            let loudFolder = try h.folder("loud")
            git.addRepo(quietFolder)
            git.addRepo(loudFolder)
            git.addRepo(try h.folder("other"))
            try PauseAndResumeTests.blockSignals(in: quietFolder)
            let quiet = try await h.startLocated("quiet")
            try await h.waitChangesIdle(quiet)
            #expect(h.model.session(quiet)?.signalsHint == .blockedBySettings)
            let loud = try await h.startLocated("loud")
            try await h.waitChangesIdle(loud)
            let other = try await h.startLocated("other")
            try await h.waitChangesIdle(other)
            try await waitUntil("other on screen") { h.model.changes.onScreen == [other] }
            @MainActor func totals(in folder: URL) -> Int {
                git.diffs.filter { $0.isTotals && $0.folder == ProjectPath.standardize(folder.path) }.count
            }
            let quietBefore = totals(in: quietFolder)
            let loudBefore = totals(in: loudFolder)

            h.model.select(quiet)
            try await waitUntil("quiet refreshed once shown") { totals(in: quietFolder) == quietBefore + 1 }
            try await h.waitChangesIdle(quiet)
            #expect(totals(in: quietFolder) == quietBefore + 1)
            #expect(h.model.changes.headerTotals(quiet) == fakeTotals)

            h.model.select(other)
            try await waitUntil("other on screen") { h.model.changes.onScreen == [other] }
            h.model.select(quiet)
            try await waitUntil("quiet refreshed again") { totals(in: quietFolder) == quietBefore + 2 }
            try await h.waitChangesIdle(quiet)
            #expect(totals(in: quietFolder) == quietBefore + 2)

            h.model.select(loud)
            try await waitUntil("loud on screen") { h.model.changes.onScreen == [loud] }
            h.model.select(other)
            try await waitUntil("other on screen again") { h.model.changes.onScreen == [other] }
            #expect(!h.model.changes.isUpdating(loud))
            #expect(totals(in: loudFolder) == loudBefore)
        }
    }

    @Test("a snapshot folder above the size limit stops since start with too large; the header uses HEAD")
    func snapshotTooLarge() async throws {
        #expect(ChangesService.defaultSnapshotSizeLimit == 1 << 30)
        let git = FakeGitRunner()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("stw-l-" + UUID().uuidString.prefix(8))
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("repo", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        git.addRepo(folder)
        let path = ProjectPath.standardize(folder.path)
        let location = GitLocation(
            toplevel: path, gitDir: path + "/.git", commonDir: path + "/.git", prefix: "", branch: "main",
            hasCommit: true, repoRoot: path, emptyTree: "4b825dc642cb6eb9a060e54bf8d69288fbee4904"
        )
        let snapshots = root.appendingPathComponent("snapshots", isDirectory: true)
        let objects = snapshots.appendingPathComponent("snap/objects", isDirectory: true)
        try FileManager.default.createDirectory(at: objects, withIntermediateDirectories: true)
        try Data(repeating: 7, count: 64 * 1024).write(to: objects.appendingPathComponent("pack"))
        let baseline = ChangesBaseline(snapshotID: "snap", tree: FakeGitRunner.baselineTree, workingRoot: path)
        func service(limit: Int64) -> ChangesService {
            ChangesService(
                runner: git,
                sleep: ManualSleeper().sleep,
                snapshotsRoot: snapshots,
                snapshotSizeLimit: limit,
                isVisible: { _ in true },
                target: { _ in
                    ChangesService.Target(
                        location: location, baseline: baseline, baselineFailed: false,
                        environment: ["PATH": "/usr/bin:/bin"], hasSignals: true
                    )
                }
            )
        }

        let tiny = service(limit: 4096)
        tiny.openSheet("t", base: .sessionStart)
        try await waitUntil("tiny limit done") { !tiny.isUpdating("t") && tiny.outcome("t", base: .lastCommit) != nil }
        #expect(tiny.outcome("t", base: .sessionStart) == .problem(.snapshotTooLarge))
        #expect(tiny.headerTotals("t") == fakeTotals)
        #expect(git.diffs.map(\.old).contains(FakeGitRunner.baselineTree) == false)

        let roomy = service(limit: ChangesService.defaultSnapshotSizeLimit)
        roomy.openSheet("r", base: .sessionStart)
        try await waitUntil("default limit done") { !roomy.isUpdating("r") && roomy.outcome("r", base: .sessionStart) != nil }
        #expect(roomy.outcome("r", base: .sessionStart) == .totals(fakeTotals))
    }

    @Test("the sheet's since is the baseline's time: the move time after a move, the original time after a history resume")
    func subtitleTime() async throws {
        let git = FakeGitRunner()
        try await withHarness(live: true, gitRunner: git) { h in
            git.addRepo(try h.folder("repo"))
            git.addRepo(try h.folder("repo.worktrees"))
            let startedAt = h.clock.now
            let (token, _) = try await h.startPrompted("repo")
            let session = try #require(h.model.session(token))
            try await waitUntil("baseline") { session.baseline != nil }
            #expect(session.baseline?.takenAt == startedAt)
            let first = session.baseline

            h.clock.advance(by: 5400)
            let movedAt = h.clock.now
            _ = try await h.model.moveToWorktree(token, name: "moved").get()
            _ = try await h.waitStarts("repo.worktrees/moved", count: 1)
            try await waitUntil("new baseline") { session.baseline != nil && session.baseline != first }
            #expect(session.baseline?.takenAt == movedAt)
            #expect(ChangesSheetContent(model: h.model, token: token).since == movedAt)

            try await h.waitSessionStart(token)
            h.route(token, .userPromptSubmit)
            h.route(token, .stop(lastAssistantMessage: "Done."))
            h.model.close(token)
            let entry = try #require(h.model.history.first)
            #expect(entry.baseline?.takenAt == movedAt)
            h.clock.advance(by: 3600)
            await h.model.resumeFromHistory(entry.id)
            let resumed = try h.newToken(except: [])
            _ = try await h.waitStarts("repo.worktrees/moved", count: 2)
            try await waitUntil("resumed located") { h.model.session(resumed)?.workingRoot != nil }
            #expect(h.model.session(resumed)?.baseline == entry.baseline)
            #expect(h.model.session(resumed)?.startedAt == movedAt.addingTimeInterval(3600))
            #expect(ChangesSheetContent(model: h.model, token: resumed).since == movedAt)
        }
    }

    @Test("at most two computations at once and never two for one session; a third waits in the queue")
    func queue() async throws {
        let git = FakeGitRunner()
        let sleeper = ManualSleeper()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("stw-q-" + UUID().uuidString.prefix(8))
        defer { try? FileManager.default.removeItem(at: root) }
        var locations: [String: GitLocation] = [:]
        for name in ["a", "b", "c"] {
            let folder = root.appendingPathComponent(name, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            git.addRepo(folder)
            let path = ProjectPath.standardize(folder.path)
            locations[name] = GitLocation(
                toplevel: path, gitDir: path + "/.git", commonDir: path + "/.git", prefix: "", branch: "main",
                hasCommit: true, repoRoot: path, emptyTree: "4b825dc642cb6eb9a060e54bf8d69288fbee4904"
            )
        }
        let service = ChangesService(
            runner: git,
            sleep: sleeper.sleep,
            snapshotsRoot: root.appendingPathComponent("snapshots", isDirectory: true),
            isVisible: { _ in true },
            target: { token in
                locations[token].map {
                    ChangesService.Target(
                        location: $0, baseline: nil, baselineFailed: true, environment: ["PATH": "/usr/bin:/bin"],
                        hasSignals: true
                    )
                }
            }
        )
        git.hold(diffs: true)
        for token in ["a", "b", "c"] {
            service.trigger(token)
        }
        try await waitUntil("three debounces wait") { sleeper.waiting == 3 }
        sleeper.fire()
        try await waitUntil("two diffs run") { git.running == 2 }
        #expect(service.running.count == 2)
        #expect(service.queued.count == 1)
        #expect(Set(service.queued).isDisjoint(with: service.running))

        let busy = try #require(service.running.sorted().first)
        service.trigger(busy)
        try await waitUntil("debounce of the busy session waits") { sleeper.waiting == 1 }
        sleeper.fire()
        try await waitUntil("the busy session waits for its own run") { service.hasPendingWork(busy) }
        #expect(service.running.contains(busy))
        #expect(service.queued.count == 1)
        #expect(git.running == 2)

        git.release()
        try await waitUntil("all done") { service.running.isEmpty && service.queued.isEmpty && git.totalsCount == 4 }
        #expect(git.maxRunning == 2)
        #expect(git.maxRunningPerFolder == 1)
        for token in ["a", "b", "c"] {
            #expect(service.outcome(token, base: .lastCommit) == .totals(fakeTotals))
            #expect(service.outcome(token, base: .sessionStart) == .problem(.noSnapshot))
        }
    }

    @Test("the sheet compares with the baseline, then with HEAD after the switch, and shows the selected file's diff")
    func bothBases() async throws {
        let git = FakeGitRunner()
        try await withHarness(gitRunner: git) { h in
            let folder = try h.folder("a")
            git.addRepo(folder)
            let token = try await h.startLocated("a")
            try await h.waitChangesIdle(token)
            let path = ProjectPath.standardize(folder.path)

            h.model.openChanges(token)
            #expect(h.model.sheet == .changes(token))
            #expect(h.model.changes.sheet?.base == .sessionStart)
            try await waitUntil("file diff since start") { h.model.changes.sheet?.fileDiff != nil }
            #expect(git.diffs.suffix(2) == [
                FakeGitRunner.Diff(folder: path, isTotals: true, old: FakeGitRunner.baselineTree),
                FakeGitRunner.Diff(folder: path, isTotals: false, old: FakeGitRunner.baselineTree),
            ])
            #expect(ChangesSheetContent(model: h.model, token: token).body == .files(fakeTotals))
            let diff = try #require(h.model.changes.sheet?.fileDiff)
            #expect(diff.change == FileChange(path: "Sources/App.swift", change: .modified, added: 3, deleted: 1))
            #expect(diff.hunks.map(\.lines.count) == [5])
            #expect(diff.truncated == false)

            h.model.changes.selectBase(.lastCommit)
            try await waitUntil("file diff since the last commit") {
                h.model.changes.sheet?.fileDiff != nil && h.model.changes.sheet?.base == .lastCommit
            }
            #expect(git.diffs.suffix(2) == [
                FakeGitRunner.Diff(folder: path, isTotals: true, old: FakeGitRunner.headTree),
                FakeGitRunner.Diff(folder: path, isTotals: false, old: FakeGitRunner.headTree),
            ])
            #expect(h.model.changes.outcome(token, base: .lastCommit) == .totals(fakeTotals))

            h.model.closeSheet()
            #expect(h.model.sheet == nil)
            #expect(h.model.changes.sheet == nil)
        }
    }

    @Test("a failed baseline leaves since start with no snapshot; the header falls back to the last commit")
    func noSnapshot() async throws {
        let git = FakeGitRunner()
        try await withHarness(gitRunner: git) { h in
            git.addRepo(try h.folder("a"))
            git.failSnapshots(1)
            let token = try await h.startLocated("a")
            let session = try #require(h.model.session(token))
            #expect(session.baselineFailed)
            #expect(session.baseline == nil)
            try await waitUntil("header totals") { h.model.changes.headerTotals(token) == fakeTotals }
            #expect(h.model.changes.outcome(token, base: .sessionStart) == .problem(.noSnapshot))
            #expect(git.diffs.map(\.old) == [FakeGitRunner.headTree])

            h.model.openChanges(token)
            #expect(h.model.changes.sheet?.base == .lastCommit)
            #expect(ChangesSheetContent(model: h.model, token: token).since == session.startedAt)
            h.model.changes.selectBase(.sessionStart)
            try await h.waitChangesIdle(token)
            #expect(ChangesSheetContent(model: h.model, token: token).body
                == .problem(L10n.string("changes.problem.noSnapshot")))
        }
    }

    @Test("a git failure shows git's message in the sheet")
    func gitFailure() async throws {
        let git = FakeGitRunner()
        try await withHarness(gitRunner: git) { h in
            git.addRepo(try h.folder("a"))
            git.setDiffFailure("fatal: bad object cccc\n")
            let token = try await h.startLocated("a")
            try await h.waitChangesIdle(token)
            h.model.openChanges(token)
            try await h.waitChangesIdle(token)
            #expect(h.model.changes.outcome(token, base: .sessionStart) == .problem(.gitFailed("fatal: bad object cccc")))
            #expect(h.model.changes.headerTotals(token) == nil)
            #expect(ChangesSheetContent(model: h.model, token: token).body
                == .problem(L10n.format("changes.problem.gitFailed", "fatal: bad object cccc")))
        }
    }

    @Test("a session waits for its baseline at most until the gate times out; a session outside git starts at once")
    func launchGate() async throws {
        let git = FakeGitRunner()
        try await withHarness(live: true, gitRunner: git) { h in
            git.addRepo(try h.folder("repo"))
            git.hold(snapshots: true)
            let token = try await h.newSession("repo")
            let session = try #require(h.model.session(token))
            try await waitUntil("the PTY waits for the gate") { session.waitsForLaunchGate }
            #expect(try h.stubPID(in: "repo") == nil)
            #expect(h.gateSleeper.requests == [SessionController.launchGateTimeout])

            h.gateSleeper.fire()
            _ = try await h.waitStarted("repo")
            #expect(session.baseline == nil)
            git.release()
            try await waitUntil("baseline after the start") { session.baseline != nil }

            let plain = try await h.newSession("plain")
            _ = try await h.waitStarted("plain")
            #expect(h.model.session(plain)?.gitLocation == .notRepository)
            #expect(h.gateSleeper.requests.count == 2)
            #expect(h.gateSleeper.waiting == 0)
        }
    }

    @Test("Cmd+D, the context menu item and the header button are off outside git and open the sheet in a repo")
    func viewChangesCommands() async throws {
        let git = FakeGitRunner()
        try await withHarness(gitRunner: git) { h in
            git.addRepo(try h.folder("repo"))
            let plain = try await h.startLocated("plain")
            #expect(h.model.session(plain)?.gitLocation == .notRepository)
            #expect(!h.model.hasChangesView(plain))
            #expect(!h.model.canViewSelectedChanges)
            #expect(ContextMenuItem.session(plain, in: h.model).contains(.viewChanges(enabled: false)))
            h.model.openChanges(plain)
            #expect(h.model.sheet == nil)

            let repo = try await h.startLocated("repo")
            #expect(h.model.canViewSelectedChanges)
            #expect(ContextMenuItem.session(repo, in: h.model).contains(.viewChanges(enabled: true)))
            h.model.viewSelectedChanges()
            #expect(h.model.sheet == .changes(repo))
            #expect(!h.model.canViewSelectedChanges)
            h.model.closeSheet()
            h.model.select(plain)
            #expect(!h.model.canViewSelectedChanges)
        }
    }

    @Test("Open in editor uses the plain text opener, reveals folders and skips deleted files")
    func openInEditor() async throws {
        let git = FakeGitRunner()
        try await withHarness(gitRunner: git) { h in
            let folder = try h.folder("a")
            git.addRepo(folder)
            try FileManager.default.createDirectory(at: folder.appendingPathComponent("Sources/App.bundle"), withIntermediateDirectories: true)
            try "x\n".write(to: folder.appendingPathComponent("Sources/App.swift"), atomically: true, encoding: .utf8)
            let token = try await h.startLocated("a")
            let root = URL(fileURLWithPath: ProjectPath.standardize(folder.path), isDirectory: true)

            h.model.openInEditor(FileChange(path: "Sources/App.swift", change: .modified, added: 1, deleted: 0), of: token)
            h.model.openInEditor(FileChange(path: "Sources/App.bundle", change: .added, added: 0, deleted: 0), of: token)
            h.model.openInEditor(FileChange(path: "Sources/Gone.swift", change: .deleted, added: 0, deleted: 4), of: token)
            #expect(h.urlOpener.openedInTextEditor.map(\.path) == [root.appendingPathComponent("Sources/App.swift").path])
            #expect(h.urlOpener.revealed.map(\.path) == [root.appendingPathComponent("Sources/App.bundle").path])
            #expect(h.urlOpener.opened == [])
        }
    }

    @Test("pruning keeps the folders of open sessions, of the archive and of snapshots in progress")
    func pruning() async throws {
        let git = FakeGitRunner()
        let record = SessionRecord(
            id: "r1", resumeSessionID: "s1", folder: "/tmp/x", workingRoot: "/tmp/x", isIndependent: false, groupID: nil,
            userName: nil, name: "x", lastActivity: nil, outcome: .done, startedAt: Date(timeIntervalSince1970: 0),
            endedAt: Date(timeIntervalSince1970: 60),
            baseline: ChangesBaseline(snapshotID: "archived", tree: String(repeating: "d", count: 40), workingRoot: "/tmp/x")
        )
        var archive = SessionArchive()
        archive.closeOpen(token: record.id, record: record)
        let harness = try AppHarness(archiveStore: RecordingArchiveStore(archive), gitRunner: git)
        let snapshots = harness.snapshotsRoot
        for name in ["current-left", "orphan", "archived"] {
            try FileManager.default.createDirectory(at: snapshots.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        do {
            try await harness.start()
            let h = harness
            try await waitUntil("left current folder removed at start") {
                !FileManager.default.fileExists(atPath: snapshots.appendingPathComponent("current-left").path)
            }
            git.addRepo(try h.folder("a"))
            let token = try await h.startLocated("a")
            let own = try #require(h.model.session(token)?.baseline?.snapshotID)
            h.model.changes.inProgress.begin("in-progress")
            for name in ["current-running", "orphan", "in-progress"] {
                try FileManager.default.createDirectory(at: snapshots.appendingPathComponent(name), withIntermediateDirectories: true)
            }
            await h.model.changes.prune(keep: { h.model.snapshotIDsInUse }, removeCurrent: false)
            let left = try FileManager.default.contentsOfDirectory(atPath: snapshots.path).sorted()
            #expect(left == ["archived", "current-running", "in-progress", own].sorted())
            h.model.changes.inProgress.end("in-progress")
        } catch {
            await harness.tearDown()
            throw error
        }
        await harness.tearDown()
    }
}
