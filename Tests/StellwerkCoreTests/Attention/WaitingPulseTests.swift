import Foundation
import Testing
@testable import StellwerkCore

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

private func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

private func state(
    _ settings: WaitingPulseSettings = WaitingPulseSettings(),
    _ episode: WaitingPulseEpisode = WaitingPulseEpisode(waitingSince: t0),
    selected: Bool = false,
    at seconds: TimeInterval
) -> WaitingPulse.State {
    WaitingPulse.state(settings: settings, episode: episode, selected: selected, now: at(seconds))
}

@Suite("Waiting pulse schedule")
struct WaitingPulseTests {
    @Test func aBurstIsThreePulsesOfTwoSeconds() {
        #expect(WaitingPulse.pulses == 3)
        #expect(abs(WaitingPulse.burstLength - 2) < 1e-9)
    }

    @Test func repeatingBurstsStartAtTheWaitStartAndEveryInterval() {
        #expect(state(at: 0).burstStart == t0)
        #expect(state(at: 2.5).burstStart == nil)
        #expect(state(at: 2.5).nextChange == at(10))
        #expect(state(at: 10).burstStart == at(10))
        #expect(state(at: 21).burstStart == at(20))
        let thirty = WaitingPulseSettings(mode: .repeating, interval: .thirty)
        #expect(state(thirty, at: 12).nextChange == at(30))
    }

    @Test func aCheckJustAfterTheWaitStartStillRunsTheFirstBurst() {
        let late = state(at: 0.05)
        #expect(late.burstStart == t0)
        #expect(late.lit)
        let once = state(WaitingPulseSettings(mode: .once), at: 0.05)
        #expect(once.burstStart == t0)
    }

    @Test func oneBurstIsLitUnlitThreeTimesAndEndsUnlit() {
        let step = WaitingPulse.halfStep
        let lit = (0..<6).map { state(at: (Double($0) + 0.5) * step).lit }
        #expect(lit == [true, false, true, false, true, false])
        let changes = (0..<6).map { state(at: (Double($0) + 0.5) * step).nextChange }
        #expect(changes == (1...6).map { at(Double($0) * step) })
        let after = state(at: WaitingPulse.burstLength)
        #expect(!after.lit)
        #expect(after.burstStart == nil)
    }

    @Test func onceRunsOneBurstAndKeepsAttentionUntilAnsweredOrSelected() {
        let once = WaitingPulseSettings(mode: .once)
        #expect(state(once, at: 0).burstStart == t0)
        let later = state(once, at: 3)
        #expect(later.burstStart == nil)
        #expect(later.nextChange == nil)
        #expect(later.attention)
        #expect(state(once, at: 10).burstStart == nil)
        #expect(!state(once, selected: true, at: 10).attention)
    }

    @Test func offAndSelectedGiveNothing() {
        #expect(state(WaitingPulseSettings(mode: .off), at: 0) == .none)
        #expect(state(selected: true, at: 0) == .none)
        #expect(state(selected: true, at: 10) == .none)
    }

    @Test func acknowledgeEndsPulsingForTheRestOfTheWait() {
        let seen = WaitingPulseEpisode(waitingSince: t0, wasSelected: true, lastDeselection: at(13))
        #expect(state(WaitingPulseSettings(), seen, at: 13) == .none)
        #expect(state(WaitingPulseSettings(), seen, at: 40) == .none)
    }

    @Test func pulseAgainStartsABurstAtTheDeselection() {
        let again = WaitingPulseSettings(afterSelection: .pulseAgain)
        let episode = WaitingPulseEpisode(waitingSince: t0, wasSelected: true, lastDeselection: at(13))
        #expect(state(again, episode, at: 13).burstStart == at(13))
        #expect(state(again, episode, at: 16).nextChange == at(23))
        #expect(state(again, episode, at: 23).burstStart == at(23))
        let onceAgain = WaitingPulseSettings(mode: .once, afterSelection: .pulseAgain)
        #expect(state(onceAgain, episode, at: 13).burstStart == at(13))
        #expect(state(onceAgain, episode, at: 23).burstStart == nil)
    }

    @Test func aWaitThatStartedWhileSelectedCountsAsSeen() {
        let startedSelected = WaitingPulseEpisode(waitingSince: t0, wasSelected: true, lastDeselection: nil)
        #expect(state(WaitingPulseSettings(), startedSelected, at: 0) == .none)
        let deselected = WaitingPulseEpisode(waitingSince: t0, wasSelected: true, lastDeselection: at(4))
        #expect(state(WaitingPulseSettings(), deselected, at: 4) == .none)
        let again = WaitingPulseSettings(afterSelection: .pulseAgain)
        #expect(state(again, startedSelected, at: 2) == .none)
        #expect(state(again, deselected, at: 4).burstStart == at(4))
    }

    @Test func aNewWaitStartsOverWithoutTheOldSelection() {
        let fresh = WaitingPulseEpisode(waitingSince: at(60))
        #expect(state(WaitingPulseSettings(), fresh, at: 60).burstStart == at(60))
        #expect(state(WaitingPulseSettings(), fresh, at: 30).nextChange == at(60))
        #expect(!state(WaitingPulseSettings(), fresh, at: 30).lit)
    }

    @Test func attentionHoldsFromTheAnchorWhileBurstsAreScheduled() {
        #expect(state(at: 0).attention)
        #expect(state(at: 5).attention)
        #expect(state(at: 95).attention)
    }
}
