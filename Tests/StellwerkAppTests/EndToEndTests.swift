import Foundation
@testable import Stellwerk
import StellwerkCore
import Testing

/// Two sessions through the real PTY, the real `stellwerk-bridge` and the socket, with the stub `claude`.
@Suite("End to end with a stub claude")
@MainActor
struct EndToEndTests {
    @Test("titles name the sessions, hooks drive waiting, an idle probe ends only its session, Stop ends as done")
    func twoSessions() async throws {
        try await withHarness(live: true) { h in
            let model = h.model
            for (folder, title, events) in [
                ("alpha", "Fix the login bug", "UserPromptSubmit PreToolUse PermissionRequest"),
                ("beta", "Write release notes", "UserPromptSubmit PreToolUse"),
            ] {
                let url = try h.folder(folder)
                try title.write(to: url.appendingPathComponent(StubClaude.titleFileName), atomically: true, encoding: .utf8)
                try events.write(to: url.appendingPathComponent(StubClaude.eventsFileName), atomically: true, encoding: .utf8)
            }
            let alpha = try await h.newSession("alpha")
            let beta = try await h.newSession("beta")
            let alphaPID = try await h.waitStarted("alpha")
            let betaPID = try await h.waitStarted("beta")
            #expect(model.session(alpha)?.probeTarget?.pid == alphaPID)
            #expect(model.session(beta)?.probeTarget?.pid == betaPID)

            try await waitUntil("titles") {
                model.sessions.map { model.displayName(of: $0) } == ["Fix the login bug", "Write release notes"]
            }
            try await waitUntil("alpha waiting for Bash") {
                model.session(alpha)?.status == .waiting(.permission(tool: "Bash"))
            }
            try await waitUntil("beta running Bash") {
                model.session(beta)?.tracker?.lastActivity == .tool(name: "Bash", summary: "touch marker.txt")
            }
            #expect(model.session(beta)?.status == .running)

            try h.writeAgents([(alphaPID, "idle"), (betaPID, "busy")])
            try await h.runProbeTick()
            #expect(model.session(alpha)?.status == .waiting(.permission(tool: "Bash")), "probe inside the quiet period")
            #expect(h.sleeper.requests.last == ActivitySchedule.activeInterval)

            h.clock.advance(by: SessionStatusTracker.activityQuietPeriod + 1)
            try await h.runProbeTick()
            #expect(model.session(alpha)?.status == .done)
            #expect(model.session(beta)?.status == .running)
            #expect(model.isLive(alpha))

            model.session(beta)?.terminalView?.send(txt: "Stop\r")
            try await waitUntil("beta done by its Stop hook") { model.session(beta)?.status == .done }
            #expect(model.session(beta)?.tracker?.lastActivity == .answer("14 files generated, build green"))
            #expect(model.isLive(beta))
            #expect(model.liveCount == 2)

            model.requestStop(beta)
            guard case .stop(beta) = model.confirmation else {
                Issue.record("stop did not ask first: \(String(describing: model.confirmation))")
                return
            }
            model.confirm(.stop(beta))
            try await waitUntil("beta process ended") { !model.isLive(beta) }
            #expect(model.session(beta)?.status == .ended)
            #expect(!SessionFiles.processIsAlive(betaPID))
            #expect(model.liveCount == 1)

            model.select(alpha)
            model.requestClose(alpha)
            guard case .close(alpha) = model.confirmation else {
                Issue.record("close of a live session did not ask first")
                return
            }
            model.confirm(.close(alpha))
            #expect(model.sessions.map(\.token) == [beta])
            #expect(model.selectedToken == beta)
            try await waitUntil("alpha process ended") { !SessionFiles.processIsAlive(alphaPID) }
        }
    }

    @Test("pause during a stub turn ends the process after the turn and the idle probe; Resume runs claude --resume")
    func pauseAndResume() async throws {
        try await withHarness(live: true) { h in
            let model = h.model
            let url = try h.folder("alpha")
            let events = url.appendingPathComponent(StubClaude.eventsFileName)
            try "UserPromptSubmit PreToolUse".write(to: events, atomically: true, encoding: .utf8)
            let alpha = try await h.newSession("alpha")
            let pid = try await h.waitStarts("alpha", count: 1)
            try await waitUntil("alpha running Bash") {
                model.session(alpha)?.tracker?.lastActivity == .tool(name: "Bash", summary: "touch marker.txt")
            }
            #expect(try h.starts(in: "alpha") == [["--session-id", alpha] + h.settingsArgument(alpha)])

            model.pause(alpha)
            #expect(model.summary(of: try #require(model.session(alpha))).pausePending)
            kill(pid, SIGUSR2)
            try await waitUntil("alpha done by its Stop hook") { model.session(alpha)?.status == .done }
            #expect(model.isLive(alpha))
            try await h.probe(pid, "idle")
            try await h.waitEnded(alpha)
            #expect(model.session(alpha)?.status == .paused)
            #expect(!SessionFiles.processIsAlive(pid))

            try FileManager.default.removeItem(at: events)
            model.resume(alpha)
            let resumed = try await h.waitStarts("alpha", count: 2)
            try await h.waitSessionStart(alpha)
            #expect(try h.starts(in: "alpha").last == ["--resume", alpha] + h.settingsArgument(alpha))
            #expect(model.session(alpha)?.tracker?.currentSessionID == alpha)
            #expect(model.session(alpha)?.probeTarget?.pid == resumed)
            #expect(model.session(alpha)?.status == .done)
            #expect(model.sessions.map(\.token) == [alpha])
            #expect(model.selectedToken == alpha)
        }
    }

    @Test("an independent session starts in its created folder and reports hooks under its launch token")
    func independentSession() async throws {
        try await withHarness(live: true) { h in
            let model = h.model
            let project = try await h.newSession("alpha")
            let solo = try await h.newIndependent("Printer setup")
            let session = try #require(model.session(solo))
            let root = ProjectPath.standardize(h.home.appendingPathComponent("claude-sessions").path)
            #expect(session.folder.deletingLastPathComponent().path == root)
            #expect(session.folder.lastPathComponent.hasSuffix("-printer-setup"))

            let pidFile = session.folder.appendingPathComponent(StubClaude.pidFileName)
            try await waitUntil("stub started in the independent folder") {
                FileManager.default.fileExists(atPath: pidFile.path)
            }
            session.terminalView?.send(txt: "UserPromptSubmit PreToolUse\r")
            try await waitUntil("independent session running Bash") {
                model.session(solo)?.tracker?.lastActivity == .tool(name: "Bash", summary: "touch marker.txt")
            }
            #expect(model.session(solo)?.status == .running)
            #expect(model.session(project)?.tracker?.lastActivity == nil)
            #expect(model.displayName(of: session) == "Printer setup")
            #expect(model.bucket(of: solo) == .independent)
        }
    }
}
