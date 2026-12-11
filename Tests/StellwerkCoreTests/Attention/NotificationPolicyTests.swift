import Foundation
import Testing
@testable import StellwerkCore

private let at = Date(timeIntervalSince1970: 1_796_461_200)
private let allOn = NotificationSettings(waiting: true, done: true, error: true, limit: true, sound: true)

private func change(
    _ from: SessionStatus,
    _ to: SessionStatus,
    processRunning: Bool = true,
    endedBy: EndCause? = nil,
    endsSubagentWait: Bool = false
) -> SessionStatusChange {
    SessionStatusChange(
        token: "t",
        from: from,
        to: to,
        processRunning: processRunning,
        endedBy: endedBy,
        turnStartedAt: at.addingTimeInterval(-90),
        at: at,
        endsSubagentWait: endsSubagentWait
    )
}

private func evaluate(
    _ change: SessionStatusChange,
    settings: NotificationSettings = allOn,
    appActive: Bool = false
) -> [NotificationCommand] {
    NotificationPolicy.evaluate(change: change, settings: settings, appActive: appActive)
}

@Suite struct NotificationPolicyTests {
    @Test func enteringWaitingDeliversOnce() {
        #expect(evaluate(change(.done, .waiting(.question))) == [.deliver(.waiting, token: "t")])
        #expect(evaluate(change(.running, .waiting(.permission(tool: "Bash")))) == [.deliver(.waiting, token: "t")])
    }

    @Test func waitingToWaitingWithOtherReasonDoesNothing() {
        #expect(evaluate(change(.waiting(.question), .waiting(.permission(tool: "Edit")))) == [])
    }

    @Test func leavingWaitingRemovesTheNotification() {
        #expect(evaluate(change(.waiting(.question), .running)) == [.removeWaiting(token: "t")])
    }

    @Test func leavingWaitingRemovesAlsoWhileTheAppIsActive() {
        #expect(evaluate(change(.waiting(.question), .running), appActive: true) == [.removeWaiting(token: "t")])
    }

    @Test func runningToDoneWithProcessRunningDeliversDone() {
        #expect(evaluate(change(.running, .done)) == [.deliver(.done, token: "t")])
    }

    @Test func waitingToDoneRemovesThenDeliversDone() {
        #expect(evaluate(change(.waiting(.question), .done)) == [
            .removeWaiting(token: "t"),
            .deliver(.done, token: "t"),
        ])
    }

    @Test func answeredSubagentWaitBackToDoneOnlyRemovesTheWaitingNotification() {
        #expect(evaluate(change(.waiting(.permission(tool: "Bash")), .done, endsSubagentWait: true)) == [
            .removeWaiting(token: "t"),
        ])
    }

    @Test func exitCausedChangeNeverDeliversDone() {
        #expect(evaluate(change(.running, .done, processRunning: false, endedBy: .process)) == [])
        #expect(evaluate(change(.running, .done, processRunning: false, endedBy: .stop)) == [])
    }

    @Test(arguments: [EndCause.process, .stop, .relaunch])
    func endedNeverDelivers(cause: EndCause) {
        #expect(evaluate(change(.running, .ended, processRunning: false, endedBy: cause)) == [])
        #expect(evaluate(change(.done, .ended, processRunning: false, endedBy: cause)) == [])
    }

    @Test func endedFromWaitingOnlyRemovesTheWaitingNotification() {
        #expect(evaluate(change(.waiting(.question), .ended, processRunning: false, endedBy: .stop)) == [
            .removeWaiting(token: "t"),
        ])
    }

    @Test func endedFromLimitOnlyRefreshesTheLimitNotification() {
        #expect(evaluate(change(.limit(resetsAt: nil), .ended, processRunning: false, endedBy: .process)) == [
            .refreshLimit,
        ])
    }

    @Test func doneFromOtherCategoriesDoesNotDeliver() {
        #expect(evaluate(change(.paused, .done)) == [])
        #expect(evaluate(change(.error(.exited(1)), .done)) == [])
    }

    @Test func errorEndedByTheProcessDelivers() {
        let failure = SessionStatus.error(.exited(1))
        #expect(evaluate(change(.running, failure, processRunning: false, endedBy: .process)) == [.deliver(.error, token: "t")])
    }

    @Test func errorWithoutEndCauseDelivers() {
        let failure = SessionStatus.error(.stopFailure(.serverError, details: "overloaded"))
        #expect(evaluate(change(.running, failure)) == [.deliver(.error, token: "t")])
    }

    @Test(arguments: [EndCause.stop, .pause, .relaunch])
    func errorRequestedByStellwerkDoesNothing(cause: EndCause) {
        let failure = SessionStatus.error(.signaled(15))
        #expect(evaluate(change(.running, failure, processRunning: false, endedBy: cause)) == [])
    }

    @Test func errorFromWaitingByStopStillRemovesTheWaitingNotification() {
        let failure = SessionStatus.error(.signaled(15))
        #expect(evaluate(change(.waiting(.question), failure, processRunning: false, endedBy: .stop)) == [
            .removeWaiting(token: "t"),
        ])
    }

    @Test func enteringLimitRefreshesTheLimitNotification() {
        #expect(evaluate(change(.running, .limit(resetsAt: nil))) == [.refreshLimit])
    }

    @Test func leavingLimitRefreshesTheLimitNotification() {
        #expect(evaluate(change(.limit(resetsAt: at), .running)) == [.refreshLimit])
    }

    @Test func limitResetChangeInsideLimitDoesNothing() {
        #expect(evaluate(change(.limit(resetsAt: nil), .limit(resetsAt: at))) == [])
    }

    @Test func waitingToLimitRemovesAndRefreshes() {
        #expect(evaluate(change(.waiting(.question), .limit(resetsAt: at))) == [
            .removeWaiting(token: "t"),
            .refreshLimit,
        ])
    }

    @Test func activeAppGetsNoDeliveryButRemovalAndRefresh() {
        #expect(evaluate(change(.running, .waiting(.question)), appActive: true) == [])
        #expect(evaluate(change(.running, .done), appActive: true) == [])
        #expect(evaluate(change(.running, .error(.exited(2)), processRunning: false, endedBy: .process), appActive: true) == [])
        #expect(evaluate(change(.limit(resetsAt: at), .waiting(.question)), appActive: true) == [.refreshLimit])
        #expect(evaluate(change(.waiting(.question), .done), appActive: true) == [.removeWaiting(token: "t")])
    }

    @Test func switchedOffKindDeliversNothing() {
        let off = NotificationSettings(waiting: false, done: false, error: false, limit: false, sound: true)

        #expect(evaluate(change(.running, .waiting(.question)), settings: off) == [])
        #expect(evaluate(change(.running, .done), settings: off) == [])
        #expect(evaluate(change(.running, .error(.exited(1)), processRunning: false, endedBy: .process), settings: off) == [])
        #expect(evaluate(change(.waiting(.question), .running), settings: off) == [.removeWaiting(token: "t")])
        #expect(evaluate(change(.running, .limit(resetsAt: nil)), settings: off) == [.refreshLimit])
    }

    @Test func eachSwitchOnlyGatesItsOwnKind() {
        let onlyDone = NotificationSettings(waiting: false, done: true, error: false, limit: false, sound: true)

        #expect(evaluate(change(.running, .waiting(.question)), settings: onlyDone) == [])
        #expect(evaluate(change(.running, .done), settings: onlyDone) == [.deliver(.done, token: "t")])
    }

    @Test func soundOffStillDelivers() {
        let silent = NotificationSettings(waiting: true, done: true, error: true, limit: true, sound: false)

        #expect(evaluate(change(.running, .waiting(.question)), settings: silent) == [.deliver(.waiting, token: "t")])
    }

    @Test func unchangedCategoryDoesNothing() {
        #expect(evaluate(change(.running, .running)) == [])
        #expect(evaluate(change(.error(.exited(1)), .error(.signaled(9)), processRunning: false, endedBy: .process)) == [])
    }
}
