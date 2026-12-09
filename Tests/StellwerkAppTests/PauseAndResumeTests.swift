import Darwin
import Foundation
@testable import Stellwerk
import StellwerkCore
import Testing

extension AppHarness {
    /// A live session in `projects/<folder>` whose first launch had Claude Code's session start and one turn.
    @discardableResult
    func startPrompted(_ folder: String) async throws -> (token: String, pid: Int32) {
        let token = try await newSession(folder)
        let pid = try await waitStarts(folder, count: 1)
        try await waitSessionStart(token)
        route(token, .userPromptSubmit)
        route(token, .stop(lastAssistantMessage: "Done."))
        #expect(model.session(token)?.status == .done)
        return (token, pid)
    }

    func waitSessionStart(_ token: String) async throws {
        let model = model
        try await waitUntil("session start of the current launch") {
            model.session(token)?.tracker?.sawSessionStart == true
        }
    }

    func waitEnded(_ token: String) async throws {
        let model = model
        try await waitUntil("process ended") { !model.isLive(token) }
    }

    /// Pauses an idle session, which ends it at once.
    func pauseIdle(_ token: String) async throws {
        model.pause(token)
        try await waitEnded(token)
        #expect(model.session(token)?.status == .paused)
    }

    /// The stub ends on its own with exit code 0, as after `/exit`.
    func exitCleanly(_ pid: Int32) {
        kill(pid, SIGUSR1)
    }

    func settingsArgument(_ token: String) -> [String] {
        ["--settings", files.settingsPath(token: launchToken(of: token))]
    }
}

@Suite("Launches, pause and resume with the stub claude")
@MainActor
struct PauseAndResumeTests {
    // MARK: Launches

    @Test("a message of an earlier launch is dropped through deliver; the current launch's message counts")
    func earlierLaunchDropped() async throws {
        try await withHarness(live: true) { h in
            let (a, _) = try await h.startPrompted("a")
            try await h.pauseIdle(a)
            h.model.resume(a)
            try await h.waitStarts("a", count: 2)
            try await h.waitSessionStart(a)
            let first = a
            let second = h.launchToken(of: a)
            #expect(second != first)
            #expect(h.model.launchIndex == [second: a])

            let event = HookEvent(sessionID: a, cwd: nil, permissionMode: nil, kind: .userPromptSubmit, toolUseID: nil)
            let stamp = Stamp(nanoseconds: clock_gettime_nsec_np(CLOCK_UPTIME_RAW))
            h.model.deliver(RoutedMessage(token: first, input: .hook(event, stamp)))
            #expect(h.model.session(a)?.status == .done)
            h.model.deliver(RoutedMessage(token: second, input: .hook(event, stamp)))
            #expect(h.model.session(a)?.status == .running)
        }
    }

    @Test("the old view's exit callback is ignored after a relaunch")
    func oldViewExitIgnored() async throws {
        try await withHarness(live: true) { h in
            let (a, _) = try await h.startPrompted("a")
            let session = try #require(h.model.session(a))
            let oldView = try #require(session.terminalView)
            try await h.pauseIdle(a)
            h.model.resume(a)
            try await h.waitStarts("a", count: 2)
            try await h.waitSessionStart(a)
            #expect(session.terminalView !== oldView)
            #expect(session.launchGeneration == 1)

            session.processTerminated(source: oldView, exitCode: 1)
            session.setTerminalTitle(source: oldView, title: "\u{2733} Old title")
            #expect(h.model.isLive(a))
            #expect(session.status == .done)
            #expect(session.claudeTitle == nil)
        }
    }

    // MARK: Pause

    @Test("pause while running: Stop alone does not end it, the idle probe after the last hook does")
    func pauseRunning() async throws {
        try await withHarness(live: true) { h in
            let (a, pid) = try await h.startPrompted("a")
            h.route(a, .userPromptSubmit)
            h.model.pause(a)
            #expect(h.model.summary(of: try #require(h.model.session(a))).pausePending)
            #expect(SessionLifecycle.of(try #require(h.model.session(a))) == .dontPause)

            h.route(a, .stop(lastAssistantMessage: "Done."))
            #expect(h.model.session(a)?.status == .done)
            #expect(h.model.isLive(a))
            try await waitUntil("fallback scheduled") { h.pauseSleeper.waiting == 1 }
            #expect(h.pauseSleeper.requests == [SessionController.pauseFallback])

            try await h.probe(pid, "idle")
            try await h.waitEnded(a)
            let session = try #require(h.model.session(a))
            #expect(session.status == .paused)
            #expect(session.tracker?.endedBy == .pause)
            #expect(session.resumeAction == .resume)
            #expect(!SessionFiles.processIsAlive(pid))
        }
    }

    @Test("a blocked Stop continues the turn while the probe reports busy; the pause waits for the next idle")
    func blockedStopNotCut() async throws {
        try await withHarness(live: true) { h in
            let (a, pid) = try await h.startPrompted("a")
            h.route(a, .userPromptSubmit)
            h.model.pause(a)
            h.route(a, .stop(lastAssistantMessage: "First."))
            try await h.probe(pid, "busy")
            #expect(h.model.isLive(a))
            #expect(h.model.session(a)?.pausePending == true)

            h.route(a, .stop(lastAssistantMessage: "Second."))
            try await h.probe(pid, "idle")
            try await h.waitEnded(a)
            #expect(h.model.session(a)?.status == .paused)
        }
    }

    @Test("without any probe result the pause ends the process 15 s after the last hook")
    func pauseFallback() async throws {
        try await withHarness(live: true) { h in
            let (a, _) = try await h.startPrompted("a")
            h.route(a, .userPromptSubmit)
            h.model.pause(a)
            h.route(a, .stop(lastAssistantMessage: "Done."))
            try await waitUntil("fallback scheduled") { h.pauseSleeper.waiting == 1 }

            h.clock.advance(by: 14)
            h.pauseSleeper.fire()
            try await waitUntil("fallback sleeps the rest") { h.pauseSleeper.requests.count == 2 }
            #expect(h.pauseSleeper.requests.last == .seconds(1))
            #expect(h.model.isLive(a))

            h.clock.advance(by: 1)
            h.pauseSleeper.fire()
            try await h.waitEnded(a)
            #expect(h.model.session(a)?.status == .paused)
        }
    }

    @Test("pause while idle and pause in limit end the process at once")
    func pauseIdleAndLimit() async throws {
        try await withHarness(live: true) { h in
            let (a, _) = try await h.startPrompted("a")
            let (b, _) = try await h.startPrompted("b")
            h.route(b, .stopFailure(.rateLimit, details: nil, lastAssistantMessage: nil))
            #expect(h.model.session(b)?.status == .limit(resetsAt: nil))

            h.model.pause(a)
            h.model.pause(b)
            try await h.waitEnded(a)
            try await h.waitEnded(b)
            #expect(h.model.session(a)?.tracker?.endedBy == .pause)
            #expect(try h.starts(in: "a").count == 1)
            #expect(h.model.session(a)?.status == .paused)
            #expect(h.model.session(b)?.status == .paused)
            #expect(h.pauseSleeper.requests.isEmpty)
        }
    }

    @Test("Don't pause withdraws a pending pause; the turn's end keeps the process running")
    func dontPause() async throws {
        try await withHarness(live: true) { h in
            let (a, pid) = try await h.startPrompted("a")
            h.route(a, .userPromptSubmit)
            h.model.pause(a)
            h.model.cancelPause(a)
            #expect(h.model.session(a)?.pausePending == false)
            #expect(SessionLifecycle.of(try #require(h.model.session(a))) == .pause(enabled: true))

            h.route(a, .stop(lastAssistantMessage: "Done."))
            try await h.probe(pid, "idle")
            #expect(h.model.isLive(a))
            #expect(h.model.session(a)?.status == .done)
            #expect(h.pauseSleeper.waiting == 0)
        }
    }

    @Test("pause is disabled for a session without signals")
    func pauseWithoutSignals() async throws {
        try await withHarness(live: true) { h in
            try Self.blockSignals(in: h.folder("a"))
            let a = try await h.newSession("a")
            try await h.waitStarts("a", count: 1)
            let session = try #require(h.model.session(a))
            #expect(session.signalsHint == .blockedBySettings)
            #expect(!session.canPause)
            #expect(SessionLifecycle.of(session) == .pause(enabled: false))
            #expect(h.model.pausableTokens(in: .ungrouped) == [])
            h.model.pause(a)
            #expect(session.pausePending == false)
            #expect(h.model.isLive(a))
        }
    }

    @Test("a crash while a pause is pending shows as error")
    func crashDuringPendingPause() async throws {
        try await withHarness(live: true) { h in
            let (a, pid) = try await h.startPrompted("a")
            h.route(a, .userPromptSubmit)
            h.model.pause(a)
            kill(pid, SIGKILL)
            try await h.waitEnded(a)
            let session = try #require(h.model.session(a))
            #expect(session.status == .error(.signaled(nil)))
            #expect(session.tracker?.endedBy == .process)
        }
    }

    // MARK: Resume and restart

    @Test("Resume of a paused, an errored and an exited session runs claude --resume with the same row")
    func resumeEndedSessions() async throws {
        try await withHarness(live: true) { h in
            let shop = try h.addGroup("Shop")
            let (paused, _) = try await h.startPrompted("paused")
            let (errored, erroredPID) = try await h.startPrompted("errored")
            let (exited, exitedPID) = try await h.startPrompted("exited")
            h.model.moveSession(paused, to: .group(shop))
            #expect(h.model.rename(.session(errored), to: "Night build"))
            h.model.setArrangement(.sideBySide)
            let panes = h.model.splitTokens

            try await h.pauseIdle(paused)
            kill(erroredPID, SIGKILL)
            h.exitCleanly(exitedPID)
            try await h.waitEnded(errored)
            try await h.waitEnded(exited)
            #expect(h.model.session(errored)?.status == .error(.signaled(nil)))
            #expect(h.model.session(exited)?.status == .ended)
            #expect(h.model.session(exited)?.tracker?.endedBy == .process)

            for (token, folder) in [(paused, "paused"), (errored, "errored"), (exited, "exited")] {
                #expect(h.model.session(token)?.resumeAction == .resume, "\(folder)")
                h.model.resume(token)
                try await h.waitStarts(folder, count: 2)
                let starts = try h.starts(in: folder)
                #expect(starts.last == ["--resume", token] + h.settingsArgument(token), "\(folder)")
                #expect(starts.last?.contains("--session-id") == false, "\(folder)")
                try await h.waitSessionStart(token)
                #expect(h.model.session(token)?.folder.lastPathComponent == folder)
            }
            #expect(h.model.sessions.map(\.token) == [paused, errored, exited])
            #expect(h.model.groupID(of: paused) == shop)
            #expect(h.model.userNames[errored] == "Night build")
            #expect(h.model.splitTokens == panes)
            #expect(h.model.selectedToken == exited)
        }
    }

    @Test("after /clear and a prompt the resume uses the new Claude session id")
    func resumeAfterClear() async throws {
        try await withHarness(live: true) { h in
            let (a, pid) = try await h.startPrompted("a")
            h.route(a, .sessionStart(source: "clear"), sessionID: "cleared-id")
            h.route(a, .userPromptSubmit)
            kill(pid, SIGKILL)
            try await h.waitEnded(a)
            #expect(h.model.session(a)?.resumeAction == .resume)
            h.model.resume(a)
            try await h.waitStarts("a", count: 2)
            #expect(try h.starts(in: "a").last == ["--resume", "cleared-id"] + h.settingsArgument(a))
        }
    }

    @Test("/clear without a prompt, then exit: Restart starts a new --session-id")
    func restartAfterClearWithoutPrompt() async throws {
        try await withHarness(live: true) { h in
            let (a, pid) = try await h.startPrompted("a")
            h.route(a, .sessionStart(source: "clear"), sessionID: "cleared-id")
            kill(pid, SIGKILL)
            try await h.waitEnded(a)
            let session = try #require(h.model.session(a))
            #expect(session.resumeAction == .restart)
            #expect(SessionLifecycle.of(session) == .restart)
            h.model.resume(a)
            try await h.waitStarts("a", count: 2)
            let launch = h.launchToken(of: a)
            #expect(launch != a)
            #expect(try h.starts(in: "a").last == ["--session-id", launch] + h.settingsArgument(a))
            #expect(h.model.sessions.map(\.token) == [a])
        }
    }

    @Test("a resume that exits 1 before Claude Code's session start makes the next action Restart")
    func failedResumeRestarts() async throws {
        try await withHarness(live: true) { h in
            let (a, _) = try await h.startPrompted("a")
            try await h.pauseIdle(a)
            try "1".write(
                to: try h.folder("a").appendingPathComponent(StubClaude.exitEarlyFileName), atomically: true, encoding: .utf8
            )
            h.model.resume(a)
            try await h.waitStarts("a", count: 2)
            try await waitUntil("resume ended") { h.model.session(a)?.status == .error(.exited(1)) }
            #expect(h.model.session(a)?.resumeAction == .restart)

            try FileManager.default.removeItem(at: try h.folder("a").appendingPathComponent(StubClaude.exitEarlyFileName))
            h.model.resume(a)
            try await h.waitStarts("a", count: 3)
            #expect(try h.starts(in: "a").last == ["--session-id", h.launchToken(of: a)] + h.settingsArgument(a))
        }
    }

    @Test("Resume then Pause at once waits for the session start, then pauses; the next action stays Resume")
    func pauseRightAfterResume() async throws {
        try await withHarness(live: true) { h in
            let (a, _) = try await h.startPrompted("a")
            try await h.pauseIdle(a)
            h.model.resume(a)
            h.model.pause(a)
            #expect(h.model.session(a)?.pausePending == true)
            #expect(h.model.session(a)?.tracker?.sawSessionStart == false)

            let pid = try await h.waitStarts("a", count: 2)
            try await h.waitSessionStart(a)
            #expect(h.model.isLive(a))
            try await h.probe(pid, "idle")
            try await h.waitEnded(a)
            #expect(h.model.session(a)?.status == .paused)
            #expect(h.model.session(a)?.resumeAction == .resume)
        }
    }

    @Test("Resume without signals, then Stop: the next action is still Resume")
    func resumeWithoutSignals() async throws {
        try await withHarness(live: true) { h in
            try Self.blockSignals(in: h.folder("a"))
            let a = try await h.newSession("a")
            try await h.waitStarts("a", count: 1)
            h.model.confirm(.stop(a))
            try await h.waitEnded(a)
            #expect(h.model.session(a)?.resumeAction == .resume)

            h.model.resume(a)
            try await h.waitStarts("a", count: 2)
            #expect(try h.starts(in: "a").last == ["--resume", a] + h.settingsArgument(a))
            h.model.confirm(.stop(a))
            try await h.waitEnded(a)
            #expect(h.model.session(a)?.status == .ended)
            #expect(h.model.session(a)?.resumeAction == .resume)
        }
    }

    @Test("a next launch without claude on the PATH shows the launch problem and keeps the status")
    func failedNextLaunch() async throws {
        try await withHarness(live: true) { h in
            let (a, _) = try await h.startPrompted("a")
            try await h.pauseIdle(a)
            try FileManager.default.removeItem(at: h.root.appendingPathComponent("bin/claude"))
            h.model.resume(a)
            let session = try #require(h.model.session(a))
            #expect(session.launchProblem == .claudeNotFound)
            #expect(session.status == .paused)
            #expect(session.launchToken == a)
            #expect(session.launchGeneration == 0)
            #expect(session.resumeAction == .resume)
            #expect(h.model.launchIndex == [a: a])
            #expect(try h.starts(in: "a").count == 1)
            let leftovers = try FileManager.default.contentsOfDirectory(atPath: h.files.directory)
                .filter { $0.hasSuffix(".settings.json") }
            #expect(leftovers == [])
        }
    }

    @Test("closing or quitting during a pending relaunch starts no new process")
    func closeDuringRelaunch() async throws {
        try await withHarness(live: true) { h in
            let (a, _) = try await h.startPrompted("a")
            let (b, _) = try await h.startPrompted("b")
            let closed = try #require(h.model.session(a))
            let quit = try #require(h.model.session(b))
            closed.relaunch()
            h.model.close(a)
            quit.relaunch()
            h.model.shutdown()
            try await waitUntil("both exits seen") { !closed.processRunning && !quit.processRunning }
            #expect(closed.tracker?.endedBy == .stop)
            #expect(quit.tracker?.endedBy == .stop)
            #expect(closed.launchGeneration == 0)
            #expect(quit.launchGeneration == 0)
            #expect(try h.starts(in: "a").count == 1)
            #expect(try h.starts(in: "b").count == 1)
        }
    }

    // MARK: Buckets

    @Test("Pause all acts on the bucket's live sessions, Resume all on its paused ones only")
    func pauseAllResumeAll() async throws {
        try await withHarness(live: true) { h in
            let shop = try h.addGroup("Shop")
            let (a, _) = try await h.startPrompted("a")
            let (b, bPID) = try await h.startPrompted("b")
            let (c, _) = try await h.startPrompted("c")
            let (outside, _) = try await h.startPrompted("outside")
            for token in [a, b, c] { h.model.moveSession(token, to: .group(shop)) }
            kill(bPID, SIGKILL)
            try await h.waitEnded(b)
            #expect(h.model.pausableTokens(in: .group(shop)) == [a, c])

            h.model.pauseAll(.group(shop))
            try await h.waitEnded(a)
            try await h.waitEnded(c)
            #expect([a, b, c].map { h.model.session($0)?.status } == [.paused, .error(.signaled(nil)), .paused])
            #expect(h.model.isLive(outside))
            #expect(h.model.pausedTokens(in: .group(shop)) == [a, c])
            #expect(ContextMenuItem.group(try #require(h.model.workspace.state.group(shop)), in: h.model).contains(
                .resumeAll(enabled: true)
            ))

            h.model.resumeAll(.group(shop))
            try await h.waitStarts("a", count: 2)
            try await h.waitStarts("c", count: 2)
            #expect(try h.starts(in: "b").count == 1)
            #expect(h.model.pausedTokens(in: .group(shop)) == [])
        }
    }

    @Test("Resume all in side by side keeps the layout and the selection")
    func resumeAllKeepsLayout() async throws {
        try await withHarness(live: true) { h in
            let (a, _) = try await h.startPrompted("a")
            let (b, _) = try await h.startPrompted("b")
            let (c, _) = try await h.startPrompted("c")
            h.model.setArrangement(.sideBySide)
            h.model.closeColumn(b)
            h.model.select(c)
            try await h.pauseIdle(a)
            try await h.pauseIdle(b)
            let panes = h.model.splitTokens
            #expect(panes == [a, c])

            h.model.resumeAll(.ungrouped)
            try await h.waitStarts("a", count: 2)
            try await h.waitStarts("b", count: 2)
            #expect(h.model.splitTokens == panes)
            #expect(h.model.selectedToken == c)
            #expect(h.model.workspace.state.arrangement == .sideBySide)
        }
    }

    // MARK: Reveal

    @Test("reveal: Tabs select, side by side inserts after the focused pane, selects and shows its page, Overview opens a tab")
    func reveal() async throws {
        try await withHarness { h in
            let shop = try h.addGroup("Shop")
            let a = try await h.newSession("a")
            let b = try await h.newSession("b")
            let c = try await h.newSession("c")
            h.model.moveSession(a, to: .group(shop))
            h.model.moveSession(b, to: .group(shop))

            h.model.select(a)
            h.model.reveal(c)
            #expect(h.model.selectedToken == c)
            #expect(h.model.workspace.state.arrangement == .tabs)

            h.model.select(a)
            h.model.showSideBySide(.group(shop))
            #expect(h.model.splitTokens == [a, b])
            h.model.reveal(c)
            #expect(h.model.splitTokens == [a, c, b])
            #expect(h.model.selectedToken == c)
            h.model.reveal(b)
            #expect(h.model.splitTokens == [a, c, b])
            #expect(h.model.selectedToken == b)

            h.model.split.editLayout { $0.columns = 1 }
            h.model.split.show(page: 0)
            h.model.reveal(b)
            #expect(h.model.splitTokens == [a, c, b])
            #expect(h.model.splitPageIndex == 2)
            #expect(h.model.selectedToken == b)

            h.model.setArrangement(.overview)
            h.model.reveal(a)
            #expect(h.model.selectedToken == a)
            #expect(h.model.workspace.state.arrangement == .tabs)
        }
    }

    static func blockSignals(in folder: URL) throws {
        let settings = folder.appendingPathComponent(".claude", isDirectory: true)
        try FileManager.default.createDirectory(at: settings, withIntermediateDirectories: true)
        try Data(#"{"disableAllHooks": true}"#.utf8).write(to: settings.appendingPathComponent("settings.json"))
    }
}
