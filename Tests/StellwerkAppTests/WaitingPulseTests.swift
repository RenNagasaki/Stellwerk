import Foundation
@testable import Stellwerk
import StellwerkCore
import Testing

extension AppHarness {
    var pulse: WaitingPulseCenter { model.pulse }

    func savePulse(_ change: (inout WaitingPulseSettings) -> Void) {
        var settings = model.workspace.state.settings
        change(&settings.waitingPulse)
        model.saveSettings(settings)
    }

    /// Moves the clock on and lets the pulse loop run once, as the real sleep would wake it.
    func pulseStep(_ seconds: TimeInterval) async throws {
        clock.advance(by: seconds)
        let target = clock.now
        let pulse = pulse
        let sleeper = pulseSleeper
        try await waitUntil("pulse loop caught up with the clock") {
            if pulse.evaluatedAt == target || !pulse.isLooping { return true }
            if sleeper.waiting > 0 { sleeper.fire() }
            return false
        }
    }

    /// Two sessions, `b` selected, `a` waiting for a permission.
    func waitingUnselected() async throws -> (a: String, b: String) {
        let a = try await newSession("a")
        let b = try await newSession("b")
        #expect(model.selectedToken == b)
        waitPermission(a)
        return (a, b)
    }
}

@Suite("Waiting pulse of tabs and panes")
@MainActor
struct WaitingPulseAppTests {
    @Test("a waiting unselected session pulses at once and every 10 s; selecting it ends the pulsing for this wait")
    func burstsUntilSelected() async throws {
        try await withHarness { h in
            let (a, b) = try await h.waitingUnselected()
            #expect(h.pulse.burstCount(a) == 1)
            #expect(h.pulse.isLit(a))
            #expect(h.pulse.showsFrame(a))
            #expect(h.pulse.burstCount(b) == 0)

            var lit: [Bool] = []
            for _ in 0..<6 {
                try await h.pulseStep(WaitingPulse.halfStep)
                lit.append(h.pulse.isLit(a))
            }
            #expect(lit == [false, true, false, true, false, false])
            #expect(h.pulse.burstCount(a) == 1)

            try await h.pulseStep(10 - WaitingPulse.burstLength)
            #expect(h.pulse.burstCount(a) == 2)
            #expect(h.pulse.isLit(a))

            h.model.select(a)
            #expect(!h.pulse.isLit(a))
            #expect(!h.pulse.showsFrame(a))
            h.model.select(b)
            #expect(!h.pulse.showsFrame(a))
            #expect(!h.pulse.isLooping)
            #expect(h.pulse.burstCount(a) == 2)
        }
    }

    @Test("answering the session ends its pulsing and forgets the wait")
    func answerStops() async throws {
        try await withHarness { h in
            let (a, _) = try await h.waitingUnselected()
            #expect(h.pulse.burstCount(a) == 1)
            h.route(a, .postToolUse(tool: "Bash"))
            #expect(h.model.session(a)?.status == .running)
            #expect(h.pulse.burstCount(a) == 0)
            #expect(!h.pulse.isLit(a))
            #expect(!h.pulse.showsFrame(a))
            #expect(!h.pulse.isLooping)
        }
    }

    @Test("a wait that starts while the session is selected counts as seen")
    func waitWhileSelected() async throws {
        try await withHarness { h in
            let a = try await h.newSession("a")
            let b = try await h.newSession("b")
            h.waitPermission(b)
            #expect(h.pulse.burstCount(b) == 0)
            h.model.select(a)
            #expect(h.pulse.burstCount(b) == 0)
            #expect(!h.pulse.showsFrame(b))
        }
    }

    @Test("off gives no burst and no frame")
    func offGivesNothing() async throws {
        try await withHarness { h in
            h.savePulse { $0.mode = .off }
            let (a, _) = try await h.waitingUnselected()
            #expect(h.pulse.burstCount(a) == 0)
            #expect(!h.pulse.showsFrame(a))
            #expect(!h.pulse.isLooping)
        }
    }

    @Test("once: one burst, then the static frame stays until the session is selected")
    func onceKeepsTheFrame() async throws {
        try await withHarness { h in
            h.savePulse { $0.mode = .once }
            let (a, _) = try await h.waitingUnselected()
            #expect(h.pulse.burstCount(a) == 1)
            for _ in 0..<6 { try await h.pulseStep(WaitingPulse.halfStep) }
            #expect(!h.pulse.isLooping)
            h.clock.advance(by: 60)
            h.pulse.refresh()
            #expect(h.pulse.burstCount(a) == 1)
            #expect(h.pulse.showsFrame(a))
            h.model.select(a)
            #expect(!h.pulse.showsFrame(a))
        }
    }

    @Test("pulse again: deselecting the still waiting session starts a new burst")
    func pulseAgainAfterDeselection() async throws {
        try await withHarness { h in
            h.savePulse { $0.afterSelection = .pulseAgain }
            let (a, b) = try await h.waitingUnselected()
            #expect(h.pulse.burstCount(a) == 1)
            h.model.select(a)
            h.clock.advance(by: 4)
            #expect(!h.pulse.isLit(a))
            h.model.select(b)
            #expect(h.pulse.burstCount(a) == 2)
            #expect(h.pulse.isLit(a))
            try await h.pulseStep(WaitingPulse.burstLength)
            try await h.pulseStep(10 - WaitingPulse.burstLength)
            #expect(h.pulse.burstCount(a) == 3)
        }
    }

    @Test("a history row selection is a deselection; leaving it selects the session again")
    func historyRowRoundTrip() async throws {
        try await withHarness { h in
            h.savePulse { $0.afterSelection = .pulseAgain }
            let (a, _) = try await h.waitingUnselected()
            let record = h.record(in: try h.folder("a"), resumeID: "1")
            h.seedHistory([record])
            h.model.select(a)
            #expect(h.pulse.burstCount(a) == 1)

            h.clock.advance(by: 3)
            h.model.selectHistory(record.id)
            #expect(h.model.selectedToken == nil)
            #expect(h.pulse.burstCount(a) == 2)
            #expect(h.pulse.isLit(a))

            h.model.showMainScreen(.sessions)
            #expect(h.model.selectedToken == a)
            #expect(!h.pulse.isLit(a))
            #expect(!h.pulse.showsFrame(a))
            #expect(h.pulse.burstCount(a) == 2)
        }
    }

    @Test("leaving a history row by selecting another session does not count as selecting the previous one")
    func historyRowToOtherSession() async throws {
        try await withHarness { h in
            let a = try await h.newSession("a")
            let b = try await h.newSession("b")
            h.model.select(a)
            let record = h.record(in: try h.folder("a"), resumeID: "1")
            h.seedHistory([record])
            h.model.selectHistory(record.id)
            h.waitPermission(a)
            #expect(h.pulse.burstCount(a) == 1)

            h.clock.advance(by: 3)
            h.model.select(b)
            #expect(h.model.selectedToken == b)
            #expect(h.pulse.showsFrame(a))
            #expect(h.pulse.burstCount(a) == 1)
            try await h.pulseStep(7)
            #expect(h.pulse.burstCount(a) == 2)
        }
    }

    @Test("a settings save reschedules: a longer interval moves the next burst, off ends the pulsing")
    func settingsChangeMidWait() async throws {
        try await withHarness { h in
            let (a, _) = try await h.waitingUnselected()
            h.savePulse { $0.interval = .thirty }
            try await h.pulseStep(WaitingPulse.burstLength)
            try await h.pulseStep(10 - WaitingPulse.burstLength)
            #expect(h.pulse.burstCount(a) == 1)
            try await h.pulseStep(20)
            #expect(h.pulse.burstCount(a) == 2)

            h.savePulse { $0.mode = .off }
            #expect(!h.pulse.isLit(a))
            #expect(!h.pulse.showsFrame(a))
            #expect(!h.pulse.isLooping)
        }
    }

    @Test("closing a waiting session forgets it")
    func closeForgets() async throws {
        try await withHarness { h in
            let (a, _) = try await h.waitingUnselected()
            #expect(h.pulse.isLit(a))
            h.model.close(a)
            #expect(h.pulse.burstCount(a) == 0)
            #expect(!h.pulse.showsFrame(a))
            #expect(!h.pulse.isLit(a))
            #expect(!h.pulse.isLooping)
        }
    }

    @Test("shutdown cancels the pulse loop")
    func shutdownCancels() async throws {
        try await withHarness { h in
            _ = try await h.waitingUnselected()
            #expect(h.pulse.isLooping)
            h.pulse.shutdown()
            #expect(!h.pulse.isLooping)
            h.pulse.refresh()
            #expect(!h.pulse.isLooping)
        }
    }

    @Test("a relaunch ends the old wait")
    func relaunchResets() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var waiting = ["a": start]
        let center = WaitingPulseCenter(WaitingPulseCenter.Dependencies(
            clock: { start },
            sleep: { _ in },
            settings: { WaitingPulseSettings() },
            waiting: { waiting },
            selected: { nil }
        ))
        center.refresh()
        #expect(center.burstCount("a") == 1)
        waiting = [:]
        center.relaunched("a")
        #expect(center.burstCount("a") == 0)
        #expect(!center.showsFrame("a"))
        center.shutdown()
    }
}
