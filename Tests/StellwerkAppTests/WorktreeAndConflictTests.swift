import Foundation
@testable import Stellwerk
import StellwerkCore
import Testing

extension AppHarness {
    /// A live session in `projects/<folder>` whose process runs and sent its `SessionStart`.
    func startLive(_ folder: String) async throws -> (token: String, pid: Int32) {
        let token = try await newSession(folder)
        let pid = try await waitStarts(folder, count: 1)
        try await waitSessionStart(token)
        return (token, pid)
    }

    func standardized(_ folder: String) throws -> String {
        ProjectPath.standardize(try self.folder(folder).path)
    }
}

@Suite("Same-folder warning and the move into an own worktree")
@MainActor
struct WorktreeAndConflictTests {
    // MARK: Same-folder warning

    @Test("two sessions in one repo conflict only once both wrote; a dismissed pair stays hidden until one closes")
    func conflictBar() async throws {
        let git = FakeGitRunner()
        try await withHarness(live: true, gitRunner: git) { h in
            git.addRepo(try h.folder("repo"))
            let (a, _) = try await h.startLive("repo/a")
            let (b, _) = try await h.startLive("repo/b")
            try await waitUntil("both located") {
                h.model.session(a)?.workingRoot != nil && h.model.session(b)?.workingRoot != nil
            }
            #expect(h.model.rename(.session(a), to: "Alpha"))
            #expect(h.model.rename(.session(b), to: "Beta"))

            h.route(a, .preToolUse(tool: "Edit"))
            h.route(b, .preToolUse(tool: "Read"))
            #expect(h.model.conflicts.isEmpty)
            #expect(h.model.conflictNotice(of: a) == nil)
            #expect(!h.model.showsConflictMark(a))

            h.route(b, .preToolUse(tool: "Write"))
            #expect(h.model.conflicts == [a: [b], b: [a]])
            #expect(h.model.conflictNotice(of: a) == ConflictNotice(names: ["Beta"], place: "a, main"))
            #expect(h.model.conflictNotice(of: b) == ConflictNotice(names: ["Alpha"], place: "b, main"))
            #expect(h.model.everConflicted == [a, b])
            #expect(h.model.showsConflictMark(a))
            #expect(h.model.showsConflictMark(b))

            h.model.dismissConflicts(of: a)
            #expect(h.model.shownConflicts(of: a) == [])
            #expect(h.model.shownConflicts(of: b) == [])
            #expect(h.model.conflictNotice(of: b) == nil)
            #expect(!h.model.showsConflictMark(a))
            #expect(!h.model.showsConflictMark(b))

            let (c, _) = try await h.startLive("repo/c")
            try await waitUntil("c located") { h.model.session(c)?.workingRoot != nil }
            #expect(h.model.rename(.session(c), to: "Gamma"))
            h.route(c, .preToolUse(tool: "NotebookEdit"))
            #expect(h.model.shownConflicts(of: a) == [c])
            #expect(h.model.conflictNotice(of: c) == ConflictNotice(names: ["Alpha", "Beta"], place: "c, main"))
            #expect(h.model.conflictNotice(of: c)?.text == L10n.format(
                "conflict.many", L10n.plural("conflict.others", 2), "c, main", "\u{201C}Alpha\u{201D}, \u{201C}Beta\u{201D}"
            ))

            h.model.close(b)
            #expect(h.model.dismissedConflicts.isEmpty)
            #expect(h.model.conflicts == [a: [c], c: [a]])
            #expect(h.model.everConflicted == [a, c])
        }
    }

    @Test("a session without signals never takes part in a conflict")
    func noSignalsNoConflict() async throws {
        let git = FakeGitRunner()
        try await withHarness(live: true, gitRunner: git) { h in
            git.addRepo(try h.folder("repo"))
            try PauseAndResumeTests.blockSignals(in: try h.folder("repo/quiet"))
            let (a, _) = try await h.startLive("repo/a")
            let quiet = try await h.newSession("repo/quiet")
            _ = try await h.waitStarts("repo/quiet", count: 1)
            try await waitUntil("located and hinted") {
                h.model.session(quiet)?.signalsHint != nil && h.model.session(quiet)?.workingRoot != nil
                    && h.model.session(a)?.workingRoot != nil
            }
            h.route(a, .preToolUse(tool: "Edit"))
            h.route(quiet, .preToolUse(tool: "Edit"))
            #expect(h.model.session(quiet)?.tracker?.hadWriteCall == true)
            #expect(h.model.conflicts.isEmpty)
        }
    }

    // MARK: Move into own worktree

    @Test("a move drops the pair's dismissal: the same two sessions in one working root again show the bar")
    func moveDropsDismissal() async throws {
        let git = FakeGitRunner()
        try await withHarness(live: true, gitRunner: git) { h in
            git.addRepo(try h.folder("repo"))
            git.addRepo(try h.folder("repo.worktrees"))
            let (a, _) = try await h.startLive("repo/a")
            let (b, _) = try await h.startLive("repo/b")
            try await waitUntil("both located") {
                h.model.session(a)?.workingRoot != nil && h.model.session(b)?.workingRoot != nil
            }
            for token in [a, b] {
                h.route(token, .userPromptSubmit)
                h.route(token, .preToolUse(tool: "Edit"))
                h.route(token, .stop(lastAssistantMessage: "Done."))
            }
            #expect(h.model.shownConflicts(of: a) == [b])
            h.model.dismissConflicts(of: a)
            #expect(h.model.dismissedConflicts == [ConflictPair(a, b)])

            _ = try await h.model.moveToWorktree(a, name: "one").get()
            _ = try await h.waitStarts("repo.worktrees/one", count: 1)
            #expect(h.model.dismissedConflicts.isEmpty)
            #expect(h.model.conflicts.isEmpty)

            try await waitUntil("a started in the worktree") { h.model.session(a)?.processRunning == true }
            try await h.waitSessionStart(a)
            _ = try await h.model.moveToWorktree(b, name: "two").get()
            _ = try await h.waitStarts("repo.worktrees/two", count: 1)
            try await h.waitSessionStart(b)
            let shared = try h.standardized("repo.worktrees")
            try await waitUntil("both in the shared root") {
                h.model.session(a)?.workingRoot == shared && h.model.session(b)?.workingRoot == shared
            }
            h.route(a, .preToolUse(tool: "Write"))
            h.route(b, .preToolUse(tool: "Write"))
            #expect(h.model.shownConflicts(of: a) == [b])
            #expect(h.model.showsConflictMark(a))
            #expect(h.model.showsConflictMark(b))
        }
    }

    @Test("a moved session keeps its column in side by side")
    func moveKeepsColumn() async throws {
        let git = FakeGitRunner()
        try await withHarness(live: true, gitRunner: git) { h in
            git.addRepo(try h.folder("repo"))
            let (left, _) = try await h.startLive("left")
            let (token, _) = try await h.startPrompted("repo")
            let (right, _) = try await h.startLive("right")
            h.model.split.editLayout { $0.columns = 3 }
            h.model.setArrangement(.sideBySide)
            #expect(h.model.splitTokens == [left, token, right])
            #expect(h.model.splitPages == [[left, token, right]])
            try await waitUntil("located") { h.model.session(token)?.repoLocation != nil }

            _ = try await h.model.moveToWorktree(token, name: "col").get()
            _ = try await h.waitStarts("repo.worktrees/col", count: 1)
            #expect(h.model.workspace.state.arrangement == .sideBySide)
            #expect(h.model.splitTokens == [left, token, right])
            #expect(h.model.splitPages == [[left, token, right]])
            #expect(h.model.splitPageIndex == 0)
            #expect(h.model.sessionsOnScreen == [left, token, right])
        }
    }

    @Test("move is off when the repo root is the home folder")
    func homeRepoUnavailable() async throws {
        let git = FakeGitRunner()
        try await withHarness(gitRunner: git) { h in
            git.addRepo(h.home)
            git.addRepo(try h.folder("repo"))
            let inHome = h.home.appendingPathComponent("work", isDirectory: true)
            try FileManager.default.createDirectory(at: inHome, withIntermediateDirectories: true)
            try await waitUntil("new session allowed") { h.model.canStartSession }
            let home = try #require(h.model.startProject(at: inHome, openAs: .tab))
            let repo = try await h.startLocated("repo")
            try await waitUntil("home session located") { h.model.session(home)?.repoLocation != nil }
            #expect(h.model.session(home)?.repoLocation?.repoRoot == ProjectPath.standardize(h.home.path))

            #expect(h.model.worktreeAvailability(of: repo) == .available)
            #expect(h.model.worktreeAvailability(of: home) == .unavailable)
            #expect(ContextMenuItem.session(home, in: h.model).contains(.moveToWorktree(.unavailable)))
            h.model.openMoveToWorktree(home)
            #expect(h.model.sheet == nil)
            #expect(await h.model.moveToWorktree(home, name: "x") == .failure(.notAvailable))
            #expect(git.worktreeAdds.isEmpty)
        }
    }

    @Test("an idle session moves into a new worktree: resumed there, same token, group and name, new baseline")
    func moveIdle() async throws {
        try await withHarness(live: true, gitRunner: SpawnCommandRunner()) { h in
            let repo = try TestRepo(try h.folder("repo"), files: ["sub/keep.txt": "keep\n", "README.md": "hello\n"])
            let group = try h.addGroup("Work")
            let (token, _) = try await h.startPrompted("repo/sub")
            #expect(h.model.moveSession(token, to: .group(group)))
            #expect(h.model.rename(.session(token), to: "Mine"))
            let other = try await h.newIndependent("Other")
            let order = h.model.sessions.map(\.token)
            let session = try #require(h.model.session(token))
            try await waitUntil("baseline") { session.baseline != nil }
            let oldBaseline = try #require(session.baseline)
            #expect(h.model.worktreeAvailability(of: token) == .available)

            let result = await h.model.moveToWorktree(token, name: "feature")
            let worktree = try h.standardized("repo.worktrees/feature")
            let expected = worktree + "/sub"
            #expect(try result.get().path == expected)
            _ = try await h.waitStarts("repo.worktrees/feature/sub", count: 1)
            let argv = try #require(try h.starts(in: "repo.worktrees/feature/sub").last)
            #expect(argv == ["--resume", token] + h.settingsArgument(token))
            #expect(try h.starts(in: "repo/sub").count == 1)

            #expect(ProjectPath.standardize(session.folder.path) == expected)
            #expect(h.model.session(token) === session)
            #expect(h.model.groupID(of: token) == group)
            #expect(h.model.displayName(of: session) == "Mine")
            #expect(h.model.sessions.map(\.token) == order)
            #expect(h.model.session(other) != nil)
            try await waitUntil("new baseline") { session.baseline != nil && session.baseline != oldBaseline }
            #expect(session.baseline?.workingRoot == worktree)
            #expect(session.workingRoot == worktree)
            #expect(h.model.moves.isEmpty)
            #expect(try repo.git(["rev-parse", "--abbrev-ref", "stellwerk/feature"]) == "stellwerk/feature")
            #expect(try repo.git(["status", "--porcelain"]) == "")
        }
    }

    @Test("a session that never had a prompt starts fresh in the worktree")
    func moveWithoutResumableID() async throws {
        try await withHarness(live: true, gitRunner: SpawnCommandRunner()) { h in
            _ = try TestRepo(try h.folder("repo"), files: ["README.md": "hello\n"])
            let (token, _) = try await h.startLive("repo")
            let session = try #require(h.model.session(token))
            try await waitUntil("baseline") { session.baseline != nil }
            #expect(session.canResume == false)

            _ = try await h.model.moveToWorktree(token, name: "fresh").get()
            _ = try await h.waitStarts("repo.worktrees/fresh", count: 1)
            let argv = try #require(try h.starts(in: "repo.worktrees/fresh").last)
            #expect(!argv.contains("--resume"))
            #expect(argv.first == "--session-id")
            #expect(ProjectPath.standardize(session.folder.path) == (try h.standardized("repo.worktrees/fresh")))
        }
    }

    @Test("a failed git worktree add keeps the session where it is and reports git's message")
    func moveFails() async throws {
        let git = FakeGitRunner()
        try await withHarness(live: true, gitRunner: git) { h in
            git.addRepo(try h.folder("repo"))
            git.setWorktreeFailure("fatal: could not create work tree dir\n")
            let (token, _) = try await h.startPrompted("repo")
            let session = try #require(h.model.session(token))
            h.model.openMoveToWorktree(token)
            #expect(h.model.sheet == .worktree(token))
            let move = try #require(h.model.worktreeMove)
            #expect(move.name == "repo")

            let result = await h.model.moveToWorktree(token, name: "x")
            #expect(result == .failure(.create(WorktreeCreateFailure(
                message: "fatal: could not create work tree dir", branchLeftBehind: nil, folderLeftBehind: nil
            ))))
            #expect(ProjectPath.standardize(session.folder.path) == (try h.standardized("repo")))
            #expect(session.processRunning)
            #expect(session.movingTo == nil)
            #expect(h.model.moves.isEmpty)
            #expect(try h.starts(in: "repo").count == 1)
            #expect(git.worktreeAdds.count == 1)
            #expect(h.model.sheet == .worktree(token))
        }
    }

    @Test("move is off outside git, on an unborn HEAD, while running, waiting or pausing, and on while idle")
    func availability() async throws {
        let git = FakeGitRunner()
        try await withHarness(live: true, gitRunner: git) { h in
            git.addRepo(try h.folder("repo"))
            git.addRepo(try h.folder("unborn"), hasCommit: false)
            let (plain, _) = try await h.startPrompted("plain")
            let (unborn, _) = try await h.startPrompted("unborn")
            let (token, pid) = try await h.startPrompted("repo")
            try await waitUntil("located") {
                [plain, unborn, token].allSatisfy { h.model.session($0)?.gitLocation != nil }
            }
            #expect(h.model.worktreeAvailability(of: plain) == .unavailable)
            #expect(h.model.worktreeAvailability(of: unborn) == .unavailable)
            #expect(ContextMenuItem.session(plain, in: h.model).contains(.moveToWorktree(.unavailable)))
            #expect(h.model.worktreeAvailability(of: token) == .available)

            h.route(token, .userPromptSubmit)
            #expect(h.model.worktreeAvailability(of: token) == .busy)
            h.route(token, .permissionRequest(tool: "Bash"))
            #expect(h.model.worktreeAvailability(of: token) == .waiting)
            h.model.openMoveToWorktree(token)
            #expect(h.model.sheet == nil)
            #expect(await h.model.moveToWorktree(token, name: "x") == .failure(.notAvailable))
            #expect(git.worktreeAdds.isEmpty)

            h.route(token, .preToolUse(tool: "Bash"))
            h.model.pause(token)
            #expect(h.model.session(token)?.pausePending == true)
            #expect(h.model.worktreeAvailability(of: token) == .busy)
            h.route(token, .stop(lastAssistantMessage: "Done."))
            try await h.probe(pid, "idle")
            try await h.waitEnded(token)
            #expect(h.model.worktreeAvailability(of: token) == .available)
        }
    }

    /// Starts a move of an idle session whose `git worktree add` is held, then starts a turn before git finishes.
    private func moveDuringTurn(_ h: AppHarness, _ git: FakeGitRunner) async throws -> (token: String, pid: Int32, folder: String) {
        git.addRepo(try h.folder("repo"))
        let (token, pid) = try await h.startPrompted("repo")
        try await waitUntil("located") { h.model.session(token)?.repoLocation != nil }
        git.hold(worktree: true)
        let model = h.model
        let move = Task { await model.moveToWorktree(token, name: "later") }
        try await waitUntil("worktree add runs") { git.worktreeAdds.count == 1 }
        #expect(h.model.worktreeAvailability(of: token) == .busy)
        h.route(token, .userPromptSubmit)
        git.release()
        let folder = try await move.value.get().path
        return (token, pid, folder)
    }

    @Test("a session that turned busy during the create moves after Stop and an idle probe; pause is off meanwhile")
    func moveAfterTurn() async throws {
        let git = FakeGitRunner()
        try await withHarness(live: true, gitRunner: git) { h in
            let (token, pid, folder) = try await moveDuringTurn(h, git)
            let session = try #require(h.model.session(token))
            #expect(folder == (try h.standardized("repo.worktrees/later")))
            #expect(session.movingTo?.path == folder)
            #expect(!session.canPause)
            #expect(h.model.moves[token]?.branch == "stellwerk/later")

            h.route(token, .stop(lastAssistantMessage: "Done."))
            #expect(session.processRunning)
            #expect(try h.starts(in: "repo").count == 1)
            try await h.probe(pid, "idle")
            _ = try await h.waitStarts("repo.worktrees/later", count: 1)
            #expect(try h.starts(in: "repo.worktrees/later").last?.prefix(2) == ["--resume", token])
            #expect(ProjectPath.standardize(session.folder.path) == folder)
            #expect(session.movingTo == nil)
            #expect(h.model.moves.isEmpty)
            #expect(h.model.moveNotices.isEmpty)
        }
    }

    @Test("Cancel of a pending move keeps the session, the worktree and the branch, and says so")
    func cancelPendingMove() async throws {
        let git = FakeGitRunner()
        try await withHarness(live: true, gitRunner: git) { h in
            let (token, pid, folder) = try await moveDuringTurn(h, git)
            let session = try #require(h.model.session(token))
            h.model.cancelPendingMove(token)
            #expect(session.movingTo == nil)
            #expect(h.model.moves.isEmpty)
            #expect(h.model.moveNotices[token] == WorktreeMoveInfo(path: folder, branch: "stellwerk/later", folder: folder))

            h.route(token, .stop(lastAssistantMessage: "Done."))
            try await h.probe(pid, "idle")
            #expect(session.processRunning)
            #expect(try h.starts(in: "repo").count == 1)
            #expect(ProjectPath.standardize(session.folder.path) == (try h.standardized("repo")))
            #expect(FileManager.default.fileExists(atPath: folder))
            #expect(git.worktreeAdds.count == 1)
            #expect(session.canPause)
        }
    }
}
