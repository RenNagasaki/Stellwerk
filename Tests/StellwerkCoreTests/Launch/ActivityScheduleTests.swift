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

    @Test func noSessionNeedsNoProbe() {
        #expect(ActivitySchedule.interval(for: []) == nil)
    }
}
