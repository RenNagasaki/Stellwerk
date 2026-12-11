import Foundation
@testable import Stellwerk
import StellwerkCore
import Testing

/// Live sessions run the stub `claude` in a real PTY.
@Suite("Stop, close and quit with live sessions")
@MainActor
struct StopAndCloseTests {
    @Test("stop asks first; cancel keeps the session running")
    func stopCancelled() async throws {
        try await withHarness(live: true) { h in
            let a = try await h.newSession("a")
            let pid = try await h.waitStarted("a")
            h.model.requestStop(a)
            guard case .stop(a) = h.model.confirmation else {
                Issue.record("expected a stop confirmation, got \(String(describing: h.model.confirmation))")
                return
            }
            h.model.dismissConfirmation()
            #expect(h.model.confirmation == nil)
            #expect(h.model.isLive(a))
            #expect(SessionFiles.processIsAlive(pid))
        }
    }

    @Test("a confirmed stop ends the process and shows the session as ended, not as error")
    func stopIsDone() async throws {
        try await withHarness(live: true) { h in
            let a = try await h.newSession("a")
            let pid = try await h.waitStarted("a")
            h.route(a, .userPromptSubmit)
            h.model.requestStop(a)
            let confirmation = try #require(h.model.confirmation)
            h.model.confirm(confirmation)
            #expect(h.model.confirmation == nil)
            try await waitUntil("process ended") { !h.model.isLive(a) }
            #expect(h.model.session(a)?.status == .ended)
            #expect(h.model.session(a)?.tracker?.lastActivity == nil)
            #expect(!SessionFiles.processIsAlive(pid))
            #expect(h.model.sessions.map(\.token) == [a])

            h.model.requestStop(a)
            #expect(h.model.confirmation == nil)
            h.model.requestClose(a)
            #expect(h.model.confirmation == nil)
            #expect(h.model.sessions.isEmpty)
        }
    }

    @Test("a process killed without a stop request shows as error")
    func killIsError() async throws {
        try await withHarness(live: true) { h in
            let a = try await h.newSession("a")
            let pid = try await h.waitStarted("a")
            kill(pid, SIGTERM)
            try await waitUntil("process ended") { !h.model.isLive(a) }
            #expect(h.model.session(a)?.status == .error(.signaled(nil)), "SwiftTerm does not pass the signal number on")
        }
    }

    @Test("close of a live session asks, then stops and removes it and selects the next one")
    func closeLive() async throws {
        try await withHarness(live: true) { h in
            let a = try await h.newSession("a")
            let b = try await h.newSession("b")
            let pidA = try await h.waitStarted("a")
            _ = try await h.waitStarted("b")
            let settings = h.files.settingsPath(token: a)
            #expect(FileManager.default.fileExists(atPath: settings))

            h.model.select(a)
            h.model.requestClose(a)
            guard case .close(a) = h.model.confirmation else {
                Issue.record("expected a close confirmation")
                return
            }
            #expect(h.model.sessions.count == 2)
            h.model.confirm(.close(a))
            #expect(h.model.sessions.map(\.token) == [b])
            #expect(h.model.selectedToken == b)
            #expect(!FileManager.default.fileExists(atPath: settings))
            try await waitUntil("process of the closed session ended") { !SessionFiles.processIsAlive(pidA) }
            #expect(h.model.isLive(b))
        }
    }

    @Test("stop group asks once for the live sessions of the group and stops only those")
    func stopGroup() async throws {
        try await withHarness(live: true) { h in
            let shop = try h.addGroup("Shop")
            let a = try await h.newSession("a")
            let b = try await h.newSession("b")
            let c = try await h.newSession("c")
            h.model.moveSession(a, to: .group(shop))
            h.model.moveSession(b, to: .group(shop))
            for name in ["a", "b", "c"] { _ = try await h.waitStarted(name) }
            #expect(h.model.liveCount == 3)

            h.model.requestStopAll(h.model.liveTokens(in: .group(shop)))
            guard case let .stopAll(tokens) = h.model.confirmation else {
                Issue.record("expected a stop-all confirmation")
                return
            }
            #expect(tokens == [a, b])
            h.model.confirm(.stopAll(tokens))
            try await waitUntil("group stopped") { !h.model.isLive(a) && !h.model.isLive(b) }
            #expect([h.model.session(a)?.status, h.model.session(b)?.status] == [.ended, .ended])
            #expect(h.model.isLive(c))
            #expect(h.model.liveCount == 1)
            #expect(h.model.liveTokens(in: .group(shop)).isEmpty)

            h.model.requestStopAll(h.model.liveTokens(in: .group(shop)))
            #expect(h.model.confirmation == nil)
            h.model.requestStopAll([a, c])
            guard case .stopAll([c]) = h.model.confirmation else {
                Issue.record("stop all must list only live sessions")
                return
            }
        }
    }

    @Test("quit stops every live session and removes the socket and settings files")
    func quit() async throws {
        try await withHarness(live: true) { harness in
            let a = try await harness.newSession("a")
            let b = try await harness.newSession("b")
            let pids = [try await harness.waitStarted("a"), try await harness.waitStarted("b")]
            #expect(harness.model.liveCount == 2)
            #expect(FileManager.default.fileExists(atPath: harness.files.socketPath))

            harness.model.shutdown()
            let model = harness.model
            try await waitUntil("sessions ended") { model.liveCount == 0 }
            #expect([model.session(a)?.status, model.session(b)?.status] == [.ended, .ended])
            #expect(pids.allSatisfy { !SessionFiles.processIsAlive($0) })
            let left = try FileManager.default.contentsOfDirectory(atPath: harness.files.directory)
            #expect(left.isEmpty)
        }
    }

    @Test("the probe asks no command while no session is live and checks again after 1 s")
    func probeIdle() async throws {
        try await withHarness { h in
            _ = try await h.newSession("a")
            try await h.runProbeTick()
            #expect(h.sleeper.requests.last == ActivityProbeService.idleRecheck)
            #expect((h.probeRunner as? RecordingRunner)?.calls == 0)
        }
    }
}
