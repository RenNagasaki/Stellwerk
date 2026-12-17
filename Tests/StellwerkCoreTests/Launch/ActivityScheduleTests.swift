import Foundation
import Testing
@testable import StellwerkCore

@Suite struct ActivityScheduleTests {
    @Test func runningWithDoneProbesEveryTwoSeconds() {
        #expect(ActivitySchedule.interval(for: [.done, .running]) == .seconds(2))
    }

    @Test func waitingProbesEveryTwoSeconds() {
        #expect(ActivitySchedule.interval(for: [.paused, .waiting(.question)]) == .seconds(2))
    }

    @Test func doneOnlyProbesEveryFiveSeconds() {
        #expect(ActivitySchedule.interval(for: [.done, .paused, .error(.exited(1))]) == .seconds(5))
    }

    @Test func pausedErrorAndLimitOnlyNeedNoProbe() {
        let statuses: [SessionStatus] = [.paused, .error(.signaled(nil)), .limit(resetsAt: Date(timeIntervalSince1970: 0))]
        #expect(ActivitySchedule.interval(for: statuses) == nil)
    }

    @Test func pendingPauseProbesAtTheActiveInterval() {
        #expect(ActivitySchedule.interval(for: [.done, .error(.exited(1))], pausePending: true) == .seconds(2))
        #expect(ActivitySchedule.interval(for: [.limit(resetsAt: nil)], pausePending: true) == .seconds(2))
        #expect(ActivitySchedule.interval(for: [.done, .error(.exited(1))], pausePending: false) == .seconds(5))
        #expect(ActivitySchedule.interval(for: [.limit(resetsAt: nil)], pausePending: false) == nil)
    }

    @Test func endedIsNeitherActiveNorDone() {
        #expect(ActivitySchedule.interval(for: [.ended]) == nil)
        #expect(ActivitySchedule.interval(for: [.ended, .paused]) == nil)
        #expect(ActivitySchedule.interval(for: [.ended, .done]) == .seconds(5))
        #expect(ActivitySchedule.interval(for: [.ended, .running]) == .seconds(2))
        #expect(ActivitySchedule.interval(for: [.ended], pausePending: true) == .seconds(2))
    }

    @Test func noSessionNeedsNoProbe() {
        #expect(ActivitySchedule.interval(for: []) == nil)
    }
}
