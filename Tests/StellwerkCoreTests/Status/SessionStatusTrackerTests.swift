import Foundation
import Testing
@testable import StellwerkCore

private let token = "00000000-0000-4000-8000-0000000000aa"
private let start = Date(timeIntervalSince1970: 1_800_000_000)

private struct Session {
    var tracker = SessionStatusTracker(launchToken: token, now: start)
    var now = start
    var nextStamp: UInt64 = 1_000

    var status: SessionStatus { tracker.status }

    mutating func hook(_ kind: HookEvent.Kind, id: String? = nil, session: String = token) {
        hook(HookEvent(sessionID: session, cwd: "/Users/example/demo", permissionMode: "default", kind: kind,
                       toolUseID: id))
    }

    mutating func hook(_ event: HookEvent) {
        nextStamp += 1
        tracker.apply(.hook(event, Stamp(nanoseconds: nextStamp)), now: now)
    }

    mutating func hook(_ kind: HookEvent.Kind, stamp: UInt64) {
        tracker.apply(.hook(HookEvent(sessionID: token, cwd: nil, permissionMode: nil, kind: kind),
                            Stamp(nanoseconds: stamp)), now: now)
    }

    mutating func hook(_ event: HookEvent, stamp: UInt64) {
        tracker.apply(.hook(event, Stamp(nanoseconds: stamp)), now: now)
    }

    mutating func activity(_ status: AgentStatus, secondsLater: TimeInterval) {
        now = now.addingTimeInterval(secondsLater)
        tracker.apply(.activity(status), now: now)
    }

    mutating func snapshot(_ snapshot: StatusLineSnapshot, stamp: UInt64? = nil) {
        nextStamp += 1
        tracker.apply(.statusLine(snapshot, Stamp(nanoseconds: stamp ?? nextStamp)), now: now)
    }
}

private func snapshot(fiveHour: RateLimitWindow? = nil, sevenDay: RateLimitWindow? = nil,
                      cost: Double? = nil) -> StatusLineSnapshot {
    StatusLineSnapshot(sessionID: token, modelID: nil, modelDisplayName: nil, totalCostUSD: cost,
                       totalInputTokens: nil, totalOutputTokens: nil, contextUsedPercentage: nil,
                       fiveHour: fiveHour, sevenDay: sevenDay)
}

private func window(_ used: Double, resetsIn seconds: TimeInterval) -> RateLimitWindow {
    RateLimitWindow(usedPercentage: used, resetsAt: start.addingTimeInterval(seconds))
}

@Suite struct SessionStatusTrackerTests {
    @Test func initialStateIsReadyWithLaunchToken() {
        let tracker = SessionStatusTracker(launchToken: token)
        #expect(tracker.status == .done)
        #expect(tracker.processRunning)
        #expect(tracker.currentSessionID == token)
        #expect(tracker.lastHookAt == nil)
        #expect(tracker.endReason == nil)
    }

    @Test func promptStartsRunning() {
        var s = Session()
        s.hook(.userPromptSubmit)
        #expect(s.status == .running)
        #expect(s.tracker.lastHookAt == start)
    }

    @Test func permissionFlowForOneBashCall() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.hook(.preToolUse(tool: "Bash"), id: "toolu_1")
        #expect(s.status == .running)
        s.hook(.permissionRequest(tool: "Bash"))
        #expect(s.status == .waiting(.permission(tool: "Bash")))
        s.hook(.postToolUse(tool: "Bash"), id: "toolu_1")
        #expect(s.status == .running)
    }

    @Test func parallelCallsKeepWaitingUntilTheirOwnPostToolUse() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.hook(.preToolUse(tool: "Bash"), id: "toolu_1")
        s.hook(.preToolUse(tool: "Bash"), id: "toolu_2")
        s.hook(.permissionRequest(tool: "Bash"))
        #expect(s.status == .waiting(.permission(tool: "Bash")))
        s.hook(.postToolUse(tool: "Bash"), id: "toolu_1")
        #expect(s.status == .waiting(.permission(tool: "Bash")))
        s.hook(.postToolUse(tool: "Bash"), id: "toolu_2")
        #expect(s.status == .running)
    }

    @Test func permissionRequestBindsToTheMostRecentOpenCallOfItsTool() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.hook(.preToolUse(tool: "Read"), id: "toolu_r")
        s.hook(.preToolUse(tool: "Bash"), id: "toolu_b")
        s.hook(.permissionRequest(tool: "Bash"))
        s.hook(.postToolUse(tool: "Read"), id: "toolu_r")
        #expect(s.status == .waiting(.permission(tool: "Bash")))
        s.hook(.postToolUse(tool: "Bash"), id: "toolu_b")
        #expect(s.status == .running)
    }

    @Test func permissionRequestWithoutOpenCallIsClearedByThatToolsEnd() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.hook(.permissionRequest(tool: "Write"))
        #expect(s.status == .waiting(.permission(tool: "Write")))
        s.hook(.postToolUse(tool: "Write"), id: "toolu_w")
        #expect(s.status == .running)
    }

    @Test func postToolUseFailureClearsLikePostToolUse() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.hook(.preToolUse(tool: "Read"), id: "toolu_3")
        s.hook(.permissionRequest(tool: "Read"))
        #expect(s.status == .waiting(.permission(tool: "Read")))
        s.hook(.postToolUseFailure(tool: "Read", error: "File does not exist.", isInterrupt: false), id: "toolu_3")
        #expect(s.status == .running)
    }

    @Test func askUserQuestionWaitsUntilItsPostToolUse() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.hook(.preToolUse(tool: "AskUserQuestion"), id: "toolu_q")
        #expect(s.status == .waiting(.question))
        s.hook(.postToolUse(tool: "AskUserQuestion"), id: "toolu_q")
        #expect(s.status == .running)
    }

    @Test func oldestPendingReasonWins() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.hook(.preToolUse(tool: "AskUserQuestion"), id: "toolu_q")
        s.hook(.preToolUse(tool: "Bash"), id: "toolu_b")
        s.hook(.permissionRequest(tool: "Bash"))
        #expect(s.status == .waiting(.question))
        s.hook(.postToolUse(tool: "AskUserQuestion"), id: "toolu_q")
        #expect(s.status == .waiting(.permission(tool: "Bash")))
    }

    @Test func elicitationDialogWhileRunningWaits() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.hook(.notification(.elicitationDialog, message: "MCP server needs input"))
        #expect(s.status == .waiting(.elicitation))
    }

    @Test func elicitationDialogWhileDoneChangesNothing() {
        var s = Session()
        s.hook(.notification(.elicitationDialog, message: "m"))
        #expect(s.status == .done)
    }

    @Test func latePermissionPromptAfterStopDoesNotReopen() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.hook(.preToolUse(tool: "Bash"), id: "toolu_1")
        s.hook(.permissionRequest(tool: "Bash"))
        s.hook(.stop(lastAssistantMessage: nil))
        s.hook(.notification(.permissionPrompt, message: "Claude needs your permission"))
        #expect(s.status == .done)
    }

    @Test func permissionPromptRestoresWaitingWhilePending() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.hook(.preToolUse(tool: "Bash"), id: "toolu_1")
        s.hook(.permissionRequest(tool: "Bash"))
        s.hook(.preCompact(trigger: "auto"))
        #expect(s.status == .running)
        s.hook(.notification(.permissionPrompt, message: "Claude needs your permission"))
        #expect(s.status == .waiting(.permission(tool: "Bash")))
    }

    @Test func idlePromptChangesNothing() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.hook(.notification(.idlePrompt, message: "Claude is waiting for your input"))
        #expect(s.status == .running)
        s.hook(.stop(lastAssistantMessage: nil))
        s.hook(.notification(.idlePrompt, message: "Claude is waiting for your input"))
        #expect(s.status == .done)
    }

    @Test func manualCompactRunsThenFinishes() {
        var s = Session()
        s.hook(.preCompact(trigger: "manual"))
        #expect(s.status == .running)
        s.hook(.sessionStart(source: "compact"))
        #expect(s.status == .running)
        s.hook(.postCompact(trigger: "manual"))
        #expect(s.status == .done)
    }

    @Test func autoCompactDuringATurnKeepsRunning() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.hook(.preCompact(trigger: "auto"))
        s.hook(.postCompact(trigger: "auto"))
        #expect(s.status == .running)
    }

    @Test func activityIdleAfterQuietPeriodEndsRunningAndWaiting() {
        var running = Session()
        running.hook(.userPromptSubmit)
        running.activity(.idle, secondsLater: 4)
        #expect(running.status == .done)

        var waiting = Session()
        waiting.hook(.userPromptSubmit)
        waiting.hook(.preToolUse(tool: "Bash"), id: "toolu_1")
        waiting.hook(.permissionRequest(tool: "Bash"))
        waiting.activity(.idle, secondsLater: 4)
        #expect(waiting.status == .done)
        waiting.activity(.busy, secondsLater: 0)
        waiting.hook(.postToolUse(tool: "Write"), id: "toolu_2")
        #expect(waiting.status == .running)
    }

    @Test func activityAtExactlyTheQuietPeriodApplies() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.activity(.idle, secondsLater: 3)
        #expect(s.status == .done)
    }

    @Test func activityShortlyAfterAHookIsIgnored() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.activity(.idle, secondsLater: 1)
        #expect(s.status == .running)
    }

    @Test func activityWithoutAnyHookApplies() {
        var s = Session()
        s.activity(.busy, secondsLater: 0)
        #expect(s.status == .running)
    }

    @Test func activityBusyFromDoneRuns() {
        var s = Session()
        s.hook(.stop(lastAssistantMessage: nil))
        s.activity(.busy, secondsLater: 5)
        #expect(s.status == .running)
    }

    @Test func activityWaitingFromRunningOrDoneWaitsForUnknownPermission() {
        var running = Session()
        running.hook(.userPromptSubmit)
        running.activity(.waiting, secondsLater: 4)
        #expect(running.status == .waiting(.permission(tool: nil)))

        var done = Session()
        done.activity(.waiting, secondsLater: 0)
        #expect(done.status == .waiting(.permission(tool: nil)))
    }

    @Test func activityBusyShortlyAfterTheDialogKeepsWaiting() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.hook(.preToolUse(tool: "AskUserQuestion"), id: "toolu_q")
        s.activity(.busy, secondsLater: 2)
        #expect(s.status == .waiting(.question))
    }

    @Test func activityBusyAfterQuietPeriodEndsAnAnsweredQuestion() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.hook(.preToolUse(tool: "AskUserQuestion"), id: "toolu_q")
        s.activity(.busy, secondsLater: 4)
        #expect(s.status == .running)
    }

    @Test func permissionRejectedWithAReasonRunsWhileClaudeWorksOn() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.hook(.preToolUse(tool: "Read", summary: "/Users/example/a"), id: "toolu_0")
        s.hook(.postToolUse(tool: "Read"), id: "toolu_0")
        s.hook(.preToolUse(tool: "Bash", summary: "make"), id: "toolu_1")
        s.hook(.permissionRequest(tool: "Bash", summary: "make"))
        s.activity(.busy, secondsLater: 5)
        #expect(s.status == .running)
        #expect(s.tracker.lastActivity == .tool(name: "Bash", summary: "make"))
        #expect(s.tracker.waitingSince == nil)

        s.hook(.preToolUse(tool: "Edit", summary: "/Users/example/b"), id: "toolu_2")
        #expect(s.status == .running)
        #expect(s.tracker.lastActivity == .tool(name: "Edit", summary: "/Users/example/b"))
    }

    @Test func approvedLongToolRunsBeforeItsPostToolUse() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.hook(.preToolUse(tool: "Bash", summary: "make"), id: "toolu_1")
        s.hook(.permissionRequest(tool: "Bash", summary: "make"))
        s.activity(.busy, secondsLater: 10)
        #expect(s.status == .running)
        s.hook(.postToolUse(tool: "Bash"), id: "toolu_1")
        #expect(s.status == .running)
    }

    @Test func activityBusyKeepsAnElicitationWaiting() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.hook(.notification(.elicitationDialog, message: "MCP server needs input"))
        s.activity(.busy, secondsLater: 4)
        #expect(s.status == .waiting(.elicitation))
    }

    @Test(arguments: [AgentStatus.idle, .busy, .waiting])
    func activityNeverChangesLimitErrorOrPaused(activity: AgentStatus) {
        var limited = Session()
        limited.hook(.stopFailure(.rateLimit, details: nil))
        limited.activity(activity, secondsLater: 10)
        #expect(limited.status == .limit(resetsAt: nil))

        var failed = Session()
        failed.hook(.stopFailure(.serverError, details: "500"))
        failed.activity(activity, secondsLater: 10)
        #expect(failed.status == .error(.stopFailure(.serverError, details: "500")))

        var paused = Session()
        paused.tracker.requestPause()
        paused.tracker.pauseTerminationSent()
        paused.tracker.processExited(.exited(143))
        paused.activity(activity, secondsLater: 10)
        #expect(paused.status == .paused)
    }

    @Test func stopFinishesAndClearsWaits() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.hook(.preToolUse(tool: "Bash"), id: "toolu_1")
        s.hook(.permissionRequest(tool: "Bash"))
        s.hook(.stop(lastAssistantMessage: "done"))
        #expect(s.status == .done)
        s.hook(.preToolUse(tool: "Read"), id: "toolu_2")
        #expect(s.status == .running)
    }

    @Test func rateLimitStopFailureIsALimitWithoutReset() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.hook(.stopFailure(.rateLimit, details: "429 Too Many Requests"))
        #expect(s.status == .limit(resetsAt: nil))
    }

    @Test func otherStopFailureIsAnError() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.hook(.stopFailure(.serverError, details: "overloaded"))
        #expect(s.status == .error(.stopFailure(.serverError, details: "overloaded")))
    }

    @Test func olderStampIsIgnored() {
        var s = Session()
        s.hook(.userPromptSubmit, stamp: 10)
        s.hook(.stop(lastAssistantMessage: nil), stamp: 30)
        s.hook(.postToolUse(tool: "Bash"), stamp: 20)
        #expect(s.status == .done)
        #expect(s.tracker.lastStamp == Stamp(nanoseconds: 30))
    }

    @Test func equalStampIsApplied() {
        var s = Session()
        s.hook(.userPromptSubmit, stamp: 10)
        s.hook(.stop(lastAssistantMessage: nil), stamp: 10)
        #expect(s.status == .done)
    }

    @Test func olderSessionEndStillRecordsTheReason() {
        var s = Session()
        s.hook(.userPromptSubmit, stamp: 10)
        s.hook(.sessionEnd(reason: "other"), stamp: 5)
        #expect(s.tracker.endReason == "other")
        #expect(s.status == .running)
    }

    @Test func clearSequenceAdoptsTheNewSessionID() throws {
        var s = Session()
        s.hook(try HookEvent.decode(Data(recordedSessionEndClear.utf8)))
        #expect(s.tracker.endReason == "clear")
        #expect(s.status == .done)
        s.hook(try HookEvent.decode(Data(recordedSessionStartClear.utf8)))
        #expect(s.tracker.currentSessionID == "00000004-0000-4000-8000-000000000004")
        #expect(s.status == .done)
        s.hook(.userPromptSubmit, session: "00000004-0000-4000-8000-000000000004")
        #expect(s.status == .running)
        #expect(s.tracker.currentSessionID == "00000004-0000-4000-8000-000000000004")
    }

    @Test func compactSessionStartKeepsStatusAndAdoptsID() throws {
        var s = Session()
        s.hook(try HookEvent.decode(Data(recordedPreCompact.utf8)))
        s.hook(try HookEvent.decode(Data(recordedSessionStartCompact.utf8)))
        #expect(s.status == .running)
        #expect(s.tracker.currentSessionID == "00000004-0000-4000-8000-000000000004")
        s.hook(try HookEvent.decode(Data(recordedPostCompact.utf8)))
        #expect(s.status == .done)
    }

    @Test func exhaustedWindowWhileDoneIsALimitWithTheLaterReset() {
        var s = Session()
        s.snapshot(snapshot(fiveHour: window(100, resetsIn: 3_600), sevenDay: window(100, resetsIn: 86_400)))
        #expect(s.status == .limit(resetsAt: start.addingTimeInterval(86_400)))
    }

    @Test func exhaustedWindowFillsInTheResetOfARateLimitStopFailure() {
        var s = Session()
        s.hook(.stopFailure(.rateLimit, details: nil))
        s.snapshot(snapshot(fiveHour: window(100, resetsIn: 3_600), sevenDay: window(40, resetsIn: 86_400)))
        #expect(s.status == .limit(resetsAt: start.addingTimeInterval(3_600)))
    }

    @Test func exhaustedWindowTurnsAnErrorIntoALimit() {
        var s = Session()
        s.hook(.stopFailure(.serverError, details: nil))
        s.snapshot(snapshot(fiveHour: window(100, resetsIn: 60)))
        #expect(s.status == .limit(resetsAt: start.addingTimeInterval(60)))
    }

    @Test func exhaustedWindowWhileRunningKeepsRunning() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.snapshot(snapshot(fiveHour: window(100, resetsIn: 3_600)))
        #expect(s.status == .running)
    }

    @Test func exhaustedWindowWithPastResetIsIgnored() {
        var s = Session()
        s.snapshot(snapshot(fiveHour: window(100, resetsIn: 0), sevenDay: window(100, resetsIn: -60)))
        #expect(s.status == .done)
    }

    @Test func almostExhaustedWindowChangesNothing() {
        var s = Session()
        s.snapshot(snapshot(fiveHour: window(99.9, resetsIn: 3_600)))
        #expect(s.status == .done)
    }

    @Test func promptLeavesTheLimit() {
        var s = Session()
        s.snapshot(snapshot(fiveHour: window(100, resetsIn: 3_600)))
        s.hook(.userPromptSubmit)
        #expect(s.status == .running)
    }

    @Test func newestSnapshotIsKeptAndAnOlderOneDropped() {
        var s = Session()
        s.snapshot(snapshot(cost: 1.5), stamp: 50)
        s.snapshot(snapshot(cost: 0.5), stamp: 40)
        #expect(s.tracker.latestSnapshot?.totalCostUSD == 1.5)
        s.snapshot(snapshot(cost: 2.0), stamp: 60)
        #expect(s.tracker.latestSnapshot?.totalCostUSD == 2.0)
    }

    @Test func snapshotsDoNotTakePartInHookOrdering() {
        var s = Session()
        s.snapshot(snapshot(cost: 1), stamp: 100)
        s.hook(.userPromptSubmit, stamp: 50)
        #expect(s.status == .running)
    }

    @Test func eventsAfterExitAreIgnored() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.tracker.processExited(.exited(0))
        s.hook(.userPromptSubmit)
        s.hook(.sessionStart(source: "startup"), session: "00000009-0000-4000-8000-000000000009")
        s.snapshot(snapshot(fiveHour: window(100, resetsIn: 3_600)))
        s.activity(.busy, secondsLater: 10)
        #expect(s.status == .ended)
        #expect(!s.tracker.processRunning)
        #expect(s.tracker.currentSessionID == token)
        #expect(s.tracker.latestSnapshot == nil)
    }

    @Test func sessionEndAfterExitSetsEndReason() {
        var s = Session()
        s.tracker.processExited(.exited(143))
        s.hook(.sessionEnd(reason: "other"))
        #expect(s.tracker.endReason == "other")
        #expect(s.status == .error(.exited(143)))
    }

    @Test func cleanExitIsEnded() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.tracker.processExited(.exited(0))
        #expect(s.status == .ended)
        #expect(!s.tracker.processRunning)
    }

    @Test func nonZeroExitIsAnError() {
        var s = Session()
        s.tracker.processExited(.exited(1))
        #expect(s.status == .error(.exited(1)))
    }

    @Test func signalIsAnError() {
        var s = Session()
        s.tracker.processExited(.signaled(9))
        #expect(s.status == .error(.signaled(9)))
    }

    @Test func swiftTermSignalIsAnErrorWithoutNumber() {
        var s = Session()
        s.tracker.processExited(ProcessExit(swiftTermExitCode: nil))
        #expect(s.status == .error(.signaled(nil)))
    }

    @Test func pauseTerminationThenExitIsPaused() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.tracker.requestPause()
        #expect(s.status == .running)
        s.hook(.stop(lastAssistantMessage: "Done."))
        s.tracker.pauseTerminationSent()
        s.tracker.processExited(.exited(143))
        #expect(s.status == .paused)
        #expect(s.tracker.endedBy == .pause)
        #expect(s.tracker.lastActivity == .answer("Done."))
    }

    @Test func secondExitReportIsIgnored() {
        var s = Session()
        s.tracker.processExited(.exited(0))
        s.tracker.processExited(.exited(1))
        #expect(s.status == .ended)
    }
}

private func forwarded(_ payload: String) throws -> HookEvent {
    try HookEvent.decode(#require(HookEnvelope.make(from: Data(payload.utf8))))
}

@Suite struct SessionActivityTrackingTests {
    @Test func preToolUseShowsTheToolWithItsSummary() throws {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.hook(try forwarded(recordedM2PreToolUseBash))
        #expect(s.tracker.lastActivity == .tool(name: "Bash", summary: "touch marker.txt"))
    }

    @Test func recordedPermissionRequestWaitsWithItsSummary() throws {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.hook(try forwarded(recordedM2PreToolUseBash))
        s.hook(try forwarded(recordedM2PermissionRequestBash))
        #expect(s.status == .waiting(.permission(tool: "Bash")))
        #expect(s.tracker.lastActivity == .waiting(.permission(tool: "Bash"), summary: "touch marker.txt"))
        s.hook(.postToolUse(tool: "Bash"), id: "toolu_00000004")
        #expect(s.status == .running)
        #expect(s.tracker.lastActivity == .tool(name: "Bash", summary: "touch marker.txt"))
    }

    @Test func recordedAskUserQuestionPairStaysAQuestion() throws {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.hook(try forwarded(recordedM2PreToolUseAskUserQuestion))
        let question = SessionActivity.waiting(.question, summary: "Möchtest du lieber Tee oder Kaffee?")
        #expect(s.status == .waiting(.question))
        #expect(s.tracker.lastActivity == question)
        s.hook(try forwarded(recordedM2PermissionRequestAskUserQuestion))
        #expect(s.status == .waiting(.question))
        #expect(s.tracker.lastActivity == question)
        s.hook(.notification(.permissionPrompt, message: "Claude needs your permission"))
        #expect(s.status == .waiting(.question))
        #expect(s.tracker.lastActivity == question)
    }

    @Test func askUserQuestionPermissionWithoutPreToolUseIsStillAQuestion() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.hook(.permissionRequest(tool: "AskUserQuestion", summary: "Tea?"))
        #expect(s.status == .waiting(.question))
        #expect(s.tracker.lastActivity == .waiting(.question, summary: "Tea?"))
    }

    @Test func waitOfAnEarlierCallStaysShownWhileALaterToolStarts() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.hook(.preToolUse(tool: "Bash", summary: "make"), id: "toolu_1")
        s.hook(.permissionRequest(tool: "Bash", summary: "make"))
        s.hook(.preToolUse(tool: "Read", summary: "/Users/example/a"), id: "toolu_2")
        #expect(s.tracker.lastActivity == .waiting(.permission(tool: "Bash"), summary: "make"))
        s.hook(.postToolUse(tool: "Bash"), id: "toolu_1")
        #expect(s.tracker.lastActivity == .tool(name: "Read", summary: "/Users/example/a"))
    }

    @Test func elicitationDialogWaitsWithoutSummary() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.hook(.notification(.elicitationDialog, message: "Server asks"))
        #expect(s.tracker.lastActivity == .waiting(.elicitation, summary: nil))
    }

    @Test func stopShowsTheFirstNonEmptyLineOfTheAnswer() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.hook(.preToolUse(tool: "Bash", summary: "make"), id: "toolu_1")
        s.hook(.stop(lastAssistantMessage: "\n  \n  Build is green.  \nDetails follow."))
        #expect(s.tracker.lastActivity == .answer("Build is green."))
    }

    @Test func stopAnswerIsCutAt200Characters() {
        var s = Session()
        let long = String(repeating: "ü", count: 199) + "xyz"
        s.hook(.stop(lastAssistantMessage: long))
        #expect(s.tracker.lastActivity == .answer(String(repeating: "ü", count: 199) + "x"))
    }

    @Test func stopWithoutOrWithBlankMessageHasNoActivity() {
        var s = Session()
        s.hook(.preToolUse(tool: "Bash", summary: "make"), id: "toolu_1")
        s.hook(.stop(lastAssistantMessage: nil))
        #expect(s.tracker.lastActivity == nil)
        s.hook(.preToolUse(tool: "Bash", summary: "make"), id: "toolu_2")
        s.hook(.stop(lastAssistantMessage: " \n "))
        #expect(s.tracker.lastActivity == nil)
    }

    @Test func recordedStopFailureFallsBackToTheLastMessage() throws {
        let payload = """
        {"session_id":"00000006-0000-4000-8000-000000000006","cwd":"/Users/example/demo","effort":{"level":"high"},"hook_event_name":"StopFailure","error":"model_not_found","last_assistant_message":"There's an issue with the selected model (claude-nonexistent-9). It may not exist or you may not have access to it. Run --model to pick a different model."}
        """
        var s = Session()
        s.hook(.userPromptSubmit)
        s.hook(try forwarded(payload))
        let failure = SessionFailure.stopFailure(.other("model_not_found"), details: nil)
        #expect(s.status == .error(failure))
        #expect(s.tracker.lastActivity == .failure(failure, text: "There's an issue with the selected model (claude-nonexistent-9). It may not exist or you may not have access to it. Run --model to pick a different model."))
    }

    @Test func stopFailureDetailsWinOverTheLastMessage() {
        var s = Session()
        s.hook(.stopFailure(.serverError, details: "500 Internal", lastAssistantMessage: "API Error"))
        #expect(s.tracker.lastActivity == .failure(.stopFailure(.serverError, details: "500 Internal"), text: "500 Internal"))
    }

    @Test func rateLimitStopFailureHasNoActivity() {
        var s = Session()
        s.hook(.preToolUse(tool: "Bash", summary: "make"), id: "toolu_1")
        s.hook(.stopFailure(.rateLimit, details: "429", lastAssistantMessage: "Limit reached"))
        #expect(s.status == .limit(resetsAt: nil))
        #expect(s.tracker.lastActivity == nil)
    }

    @Test func exitErrorAndSignalAreFailuresWithoutText() {
        var exited = Session()
        exited.hook(.preToolUse(tool: "Bash", summary: "make"), id: "toolu_1")
        exited.tracker.processExited(.exited(2))
        #expect(exited.tracker.lastActivity == .failure(.exited(2), text: nil))
        var signaled = Session()
        signaled.tracker.processExited(.signaled(9))
        #expect(signaled.tracker.lastActivity == .failure(.signaled(9), text: nil))
    }

    @Test func cleanExitKeepsTheLastAnswer() {
        var s = Session()
        s.hook(.stop(lastAssistantMessage: "Done."))
        s.tracker.processExited(.exited(0))
        #expect(s.tracker.lastActivity == .answer("Done."))
    }

    @Test func promptClearsTheActivityOfThePreviousTurn() {
        var s = Session()
        s.hook(.stop(lastAssistantMessage: "Done."))
        s.hook(.userPromptSubmit)
        #expect(s.tracker.lastActivity == nil)
    }

    @Test func probeIdleAfterADeniedPermissionShowsTheLastToolNotTheWait() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.hook(.preToolUse(tool: "Read", summary: "/Users/example/a"), id: "toolu_1")
        s.hook(.postToolUse(tool: "Read"), id: "toolu_1")
        s.hook(.preToolUse(tool: "Bash", summary: "rm out"), id: "toolu_2")
        s.hook(.permissionRequest(tool: "Bash", summary: "rm out"))
        s.activity(.idle, secondsLater: SessionStatusTracker.activityQuietPeriod)
        #expect(s.status == .done)
        #expect(s.tracker.lastActivity == .tool(name: "Bash", summary: "rm out"))
    }

    @Test func probeIdleWithoutAToolInTheTurnClearsTheWait() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.hook(.permissionRequest(tool: "Bash", summary: "rm out"))
        s.activity(.idle, secondsLater: SessionStatusTracker.activityQuietPeriod)
        #expect(s.status == .done)
        #expect(s.tracker.lastActivity == nil)
    }

    @Test func probeIdleWithinTheQuietPeriodKeepsTheWait() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.hook(.permissionRequest(tool: "Bash", summary: "rm out"))
        s.activity(.idle, secondsLater: 1)
        #expect(s.tracker.lastActivity == .waiting(.permission(tool: "Bash"), summary: "rm out"))
    }

    @Test func probeWaitingShowsAnUnknownPermission() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.activity(.waiting, secondsLater: SessionStatusTracker.activityQuietPeriod)
        #expect(s.tracker.lastActivity == .waiting(.permission(tool: nil), summary: nil))
    }

    @Test func statusSinceStartsAtLaunchAndMovesOnlyWithTheStatus() {
        var tracker = SessionStatusTracker(launchToken: token, now: start)
        #expect(tracker.statusSince == start)
        let first = start.addingTimeInterval(10)
        tracker.apply(.hook(HookEvent(sessionID: token, cwd: nil, permissionMode: nil, kind: .userPromptSubmit),
                            Stamp(nanoseconds: 1)), now: first)
        #expect(tracker.statusSince == first)
        tracker.apply(.hook(HookEvent(sessionID: token, cwd: nil, permissionMode: nil,
                                      kind: .preToolUse(tool: "Bash", summary: "make"), toolUseID: "toolu_1"),
                            Stamp(nanoseconds: 2)), now: start.addingTimeInterval(20))
        #expect(tracker.status == .running)
        #expect(tracker.statusSince == first)
        let exit = start.addingTimeInterval(30)
        tracker.processExited(.exited(1), now: exit)
        #expect(tracker.statusSince == exit)
        tracker.processExited(.exited(0), now: start.addingTimeInterval(40))
        #expect(tracker.statusSince == exit)
    }

    @Test func statusSinceMovesOnACleanExitFromDone() {
        var tracker = SessionStatusTracker(launchToken: token, now: start)
        tracker.processExited(.exited(0), now: start.addingTimeInterval(5))
        #expect(tracker.status == .ended)
        #expect(tracker.statusSince == start.addingTimeInterval(5))
    }

    @Test func stopRequestThenSigtermIsEndedWithoutActivity() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.hook(.preToolUse(tool: "Bash", summary: "make"), id: "toolu_1")
        s.tracker.requestStop()
        #expect(s.status == .running)
        s.tracker.processExited(.exited(143))
        #expect(s.status == .ended)
        #expect(s.tracker.lastActivity == nil)
    }

    @Test func stopRequestThenSignalIsEnded() {
        var s = Session()
        s.tracker.requestStop()
        s.tracker.processExited(.signaled(nil))
        #expect(s.status == .ended)
    }

    @Test func sigtermWithoutStopRequestIsAnError() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.tracker.processExited(.exited(143))
        #expect(s.status == .error(.exited(143)))
        #expect(s.tracker.lastActivity == .failure(.exited(143), text: nil))
    }
}

private let resumedID = "00000009-0000-4000-8000-000000000009"
private let clearedID = "00000004-0000-4000-8000-000000000004"

private func at(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }

@Suite struct SessionLaunchLifecycleTests {
    @Test func resumedLaunchStartsWithTheResumedSessionID() {
        var s = Session(tracker: SessionStatusTracker(launchToken: token, resumedSessionID: resumedID, now: start))
        #expect(s.tracker.currentSessionID == resumedID)
        #expect(s.status == .done)
        #expect(s.tracker.endedBy == nil)
        #expect(!s.tracker.sawSessionStart)
        #expect(s.tracker.promptedSessionIDs.isEmpty)
        s.hook(.userPromptSubmit, session: resumedID)
        #expect(s.tracker.promptedSessionIDs == [resumedID])
    }

    @Test func sessionStartIsRecordedEvenWithAnOlderStamp() {
        var s = Session()
        s.hook(.userPromptSubmit, stamp: 50)
        s.hook(.sessionStart(source: "resume"), stamp: 10)
        #expect(s.tracker.sawSessionStart)
        #expect(s.status == .running)
    }

    @Test func promptedIDsFollowClearOnlyAfterAPrompt() throws {
        var s = Session()
        s.hook(.userPromptSubmit)
        #expect(s.tracker.promptedSessionIDs == [token])
        s.hook(try HookEvent.decode(Data(recordedSessionStartClear.utf8)))
        #expect(s.tracker.currentSessionID == clearedID)
        #expect(s.tracker.promptedSessionIDs == [token])
        s.hook(.userPromptSubmit, session: clearedID)
        #expect(s.tracker.promptedSessionIDs == [token, clearedID])
    }

    @Test func turnStartsOnPromptAndOnBusyFromDone() {
        var s = Session()
        #expect(s.tracker.turnStartedAt == nil)
        s.hook(.userPromptSubmit)
        #expect(s.tracker.turnStartedAt == start)
        s.now = at(20)
        s.hook(.stop(lastAssistantMessage: "Done."))
        #expect(s.tracker.turnStartedAt == start)
        s.activity(.busy, secondsLater: 10)
        #expect(s.status == .running)
        #expect(s.tracker.turnStartedAt == at(30))
        s.now = at(40)
        s.hook(.userPromptSubmit)
        #expect(s.tracker.turnStartedAt == at(40))
    }

    @Test func waitingSinceIsKeptAcrossWaitingReasons() {
        var s = Session()
        s.hook(.userPromptSubmit)
        #expect(s.tracker.waitingSince == nil)
        s.hook(.preToolUse(tool: "Bash"), id: "toolu_1")
        s.now = at(5)
        s.hook(.permissionRequest(tool: "Bash"))
        #expect(s.tracker.waitingSince == at(5))
        s.now = at(8)
        s.hook(.preToolUse(tool: "AskUserQuestion"), id: "toolu_2")
        s.now = at(9)
        s.hook(.postToolUse(tool: "Bash"), id: "toolu_1")
        #expect(s.status == .waiting(.question))
        #expect(s.tracker.waitingSince == at(5))
        s.now = at(12)
        s.hook(.postToolUse(tool: "AskUserQuestion"), id: "toolu_2")
        #expect(s.status == .running)
        #expect(s.tracker.waitingSince == nil)
        s.activity(.waiting, secondsLater: 4)
        #expect(s.tracker.waitingSince == at(16))
    }

    @Test func waitingSinceEndsWithTheProcess() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.hook(.permissionRequest(tool: "Bash"))
        #expect(s.tracker.waitingSince == start)
        s.tracker.processExited(.exited(1), now: at(3))
        #expect(s.tracker.waitingSince == nil)
    }

    @Test func pauseWhileRunningBecomesDueOnStop() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.tracker.requestPause()
        #expect(s.tracker.pausePending)
        #expect(!s.tracker.pauseDue)
        s.hook(.stop(lastAssistantMessage: "Done."))
        #expect(s.tracker.pauseDue)
    }

    @Test func pauseWhileRunningBecomesDueOnProbeIdle() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.tracker.requestPause()
        s.activity(.idle, secondsLater: 2)
        #expect(!s.tracker.pauseDue)
        s.activity(.idle, secondsLater: 2)
        #expect(s.status == .done)
        #expect(s.tracker.pauseDue)
    }

    @Test func pauseWhileWaitingBecomesDueOnlyAfterTheAnswerAndStop() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.hook(.preToolUse(tool: "Bash"), id: "toolu_1")
        s.hook(.permissionRequest(tool: "Bash"))
        s.tracker.requestPause()
        #expect(!s.tracker.pauseDue)
        s.hook(.postToolUse(tool: "Bash"), id: "toolu_1")
        #expect(!s.tracker.pauseDue)
        s.hook(.stop(lastAssistantMessage: nil))
        #expect(s.tracker.pauseDue)
    }

    @Test func pauseIsDueAtOnceWhenIdleLimitedOrFailed() {
        var idle = Session()
        idle.tracker.requestPause()
        #expect(idle.tracker.pauseDue)

        var limited = Session()
        limited.hook(.stopFailure(.rateLimit, details: nil))
        limited.tracker.requestPause()
        #expect(limited.tracker.pauseDue)

        var failed = Session()
        failed.hook(.stopFailure(.serverError, details: "500"))
        failed.tracker.requestPause()
        #expect(failed.tracker.pauseDue)
    }

    @Test func cancelledPauseIsNotDueAndAnExitIsAnError() {
        var s = Session()
        s.tracker.requestPause()
        s.tracker.cancelPause()
        #expect(!s.tracker.pausePending)
        #expect(!s.tracker.pauseDue)
        s.tracker.processExited(.exited(143))
        #expect(s.status == .error(.exited(143)))
        #expect(s.tracker.endedBy == .process)
    }

    @Test func pauseRequestAfterExitIsIgnored() {
        var s = Session()
        s.tracker.processExited(.exited(0))
        s.tracker.requestPause()
        #expect(!s.tracker.pausePending)
        #expect(!s.tracker.pauseDue)
        #expect(s.status == .ended)
        #expect(s.tracker.endedBy == .process)
    }

    @Test func pausedExitClearsThePendingPause() {
        var s = Session()
        s.tracker.requestPause()
        s.tracker.pauseTerminationSent()
        s.tracker.processExited(.exited(143))
        #expect(s.status == .paused)
        #expect(s.tracker.endedBy == .pause)
        #expect(!s.tracker.pausePending)
        #expect(!s.tracker.pauseDue)
    }

    @Test(arguments: [ProcessExit.exited(1), .exited(143), .signaled(9)])
    func exitWhileAPauseIsOnlyPendingMapsAsWithoutAPause(exit: ProcessExit) {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.tracker.requestPause()
        s.tracker.processExited(exit)
        #expect(s.tracker.endedBy == .process)
        #expect(!s.tracker.pausePending)
        switch exit {
        case let .exited(code):
            #expect(s.status == .error(.exited(code)))
            #expect(s.tracker.lastActivity == .failure(.exited(code), text: nil))
        case let .signaled(signal):
            #expect(s.status == .error(.signaled(signal)))
        }
    }

    @Test func cleanExitWhileAPauseIsOnlyPendingIsEnded() {
        var s = Session()
        s.tracker.requestPause()
        s.tracker.processExited(.exited(0))
        #expect(s.status == .ended)
        #expect(s.tracker.endedBy == .process)
    }

    @Test func pauseTerminationWithoutAPendingPauseIsIgnored() {
        var s = Session()
        s.tracker.pauseTerminationSent()
        s.tracker.processExited(.exited(143))
        #expect(s.status == .error(.exited(143)))
        #expect(s.tracker.endedBy == .process)
    }

    @Test func relaunchClearsAPendingPauseAndBlocksANewOne() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.tracker.requestPause()
        s.tracker.requestRelaunch()
        #expect(!s.tracker.pausePending)
        s.tracker.requestPause()
        #expect(!s.tracker.pausePending)
        #expect(!s.tracker.pauseDue)
    }

    @Test(arguments: [ProcessExit.exited(143), .exited(1), .exited(0), .signaled(15)])
    func relaunchExitIsEndedWithoutFailure(exit: ProcessExit) {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.hook(.preToolUse(tool: "Bash", summary: "make"), id: "toolu_1")
        s.tracker.requestRelaunch()
        s.tracker.processExited(exit)
        #expect(s.status == .ended)
        #expect(s.tracker.endedBy == .relaunch)
        #expect(s.tracker.lastActivity == .tool(name: "Bash", summary: "make"))
    }

    @Test func relaunchRequestAfterExitIsIgnored() {
        var s = Session()
        s.tracker.processExited(.exited(1))
        s.tracker.requestRelaunch()
        #expect(s.status == .error(.exited(1)))
        #expect(s.tracker.endedBy == .process)
    }

    @Test func relaunchWinsOverASentPauseTermination() {
        var s = Session()
        s.tracker.requestPause()
        s.tracker.pauseTerminationSent()
        s.tracker.requestRelaunch()
        s.tracker.processExited(.exited(143))
        #expect(s.status == .ended)
        #expect(s.tracker.endedBy == .relaunch)
    }

    @Test func stopWinsOverRelaunchAndPause() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.tracker.requestPause()
        s.tracker.pauseTerminationSent()
        s.tracker.requestRelaunch()
        s.tracker.requestStop()
        s.tracker.processExited(.exited(143))
        #expect(s.status == .ended)
        #expect(s.tracker.endedBy == .stop)
        #expect(s.tracker.lastActivity == nil)
    }

    @Test func stopClearsAPendingPauseAndBlocksANewOne() {
        var s = Session()
        s.tracker.requestPause()
        s.tracker.requestStop()
        #expect(!s.tracker.pausePending)
        s.tracker.requestPause()
        #expect(!s.tracker.pausePending)
        s.tracker.processExited(.exited(143))
        #expect(s.status == .ended)
        #expect(s.tracker.endedBy == .stop)
    }

    @Test func rateLimitStopFailureInterruptsTheTurn() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.hook(.stopFailure(.rateLimit, details: nil))
        #expect(s.status == .limit(resetsAt: nil))
        #expect(s.tracker.limitInterruptedTurn)
    }

    @Test func rateLimitStopFailureKeepsTheResetUnknownEvenAfterAnExhaustedSnapshot() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.snapshot(snapshot(fiveHour: window(100, resetsIn: 600)))
        s.hook(.stopFailure(.rateLimit, details: nil))
        #expect(s.status == .limit(resetsAt: nil))
        #expect(s.tracker.limitInterruptedTurn)
    }

    @Test func exhaustedSnapshotThenProbeIdleIsALimitWithTheLatestResetOfTheTurn() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.snapshot(snapshot(fiveHour: window(100, resetsIn: 3_600)))
        s.snapshot(snapshot(fiveHour: window(100, resetsIn: 1_800), sevenDay: window(100, resetsIn: 7_200)))
        s.snapshot(snapshot(fiveHour: window(100, resetsIn: 1_800)))
        #expect(s.status == .running)
        #expect(!s.tracker.limitInterruptedTurn)
        s.activity(.idle, secondsLater: 4)
        #expect(s.status == .limit(resetsAt: at(7_200)))
        #expect(s.tracker.limitInterruptedTurn)
    }

    @Test func exhaustedSnapshotWhileWaitingThenProbeIdleIsALimit() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.hook(.permissionRequest(tool: "Bash"))
        s.snapshot(snapshot(sevenDay: window(100, resetsIn: 900)))
        #expect(s.status == .waiting(.permission(tool: "Bash")))
        s.activity(.idle, secondsLater: 4)
        #expect(s.status == .limit(resetsAt: at(900)))
        #expect(s.tracker.limitInterruptedTurn)
    }

    @Test func almostExhaustedSnapshotThenProbeIdleIsDone() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.snapshot(snapshot(fiveHour: window(99, resetsIn: 600)))
        s.activity(.idle, secondsLater: 4)
        #expect(s.status == .done)
        #expect(!s.tracker.limitInterruptedTurn)
    }

    @Test func exhaustedSnapshotThenStopIsNotAnInterruption() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.snapshot(snapshot(fiveHour: window(100, resetsIn: 600)))
        s.hook(.stop(lastAssistantMessage: "Done."))
        #expect(s.status == .done)
        s.snapshot(snapshot(fiveHour: window(100, resetsIn: 600)))
        #expect(s.status == .limit(resetsAt: at(600)))
        #expect(!s.tracker.limitInterruptedTurn)
    }

    @Test func exhaustedResetOfAStoppedTurnDoesNotCarryIntoTheNextTurn() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.snapshot(snapshot(fiveHour: window(100, resetsIn: 600)))
        s.hook(.stop(lastAssistantMessage: nil))
        s.hook(.userPromptSubmit)
        s.activity(.idle, secondsLater: 4)
        #expect(s.status == .done)
        #expect(!s.tracker.limitInterruptedTurn)
    }

    @Test func idleSessionFlippedToLimitByASnapshotIsNotInterrupted() {
        var s = Session()
        s.snapshot(snapshot(fiveHour: window(100, resetsIn: 600)))
        #expect(s.status == .limit(resetsAt: at(600)))
        #expect(!s.tracker.limitInterruptedTurn)
    }

    @Test func otherStopFailureAfterAnExhaustedSnapshotIsAnInterruptedError() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.snapshot(snapshot(fiveHour: window(100, resetsIn: 600)))
        s.hook(.stopFailure(.serverError, details: "500"))
        #expect(s.status == .error(.stopFailure(.serverError, details: "500")))
        #expect(s.tracker.limitInterruptedTurn)
    }

    @Test func promptClearsTheInterruption() {
        var s = Session()
        s.hook(.stopFailure(.rateLimit, details: nil))
        s.hook(.userPromptSubmit)
        #expect(s.status == .running)
        #expect(!s.tracker.limitInterruptedTurn)
    }

    @Test func exitClearsTheInterruption() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.hook(.stopFailure(.rateLimit, details: nil))
        s.tracker.processExited(.exited(0))
        #expect(!s.tracker.limitInterruptedTurn)
    }

    @Test func laterSnapshotFillsTheResetAndKeepsTheInterruption() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.hook(.stopFailure(.rateLimit, details: nil))
        s.snapshot(snapshot(fiveHour: window(100, resetsIn: 600)))
        #expect(s.status == .limit(resetsAt: at(600)))
        #expect(s.tracker.limitInterruptedTurn)
    }
}

@Suite struct TrackerRecordFieldsTests {
    @Test func readOnlyToolsAreNoWriteCall() {
        var s = Session()
        #expect(!s.tracker.hadWriteCall)
        s.hook(.userPromptSubmit)
        s.hook(.preToolUse(tool: "Read"), id: "toolu_1")
        s.hook(.preToolUse(tool: "Grep"), id: "toolu_2")
        s.hook(.permissionRequest(tool: "Read"))
        #expect(!s.tracker.hadWriteCall)
    }

    @Test(arguments: ["Write", "Edit", "MultiEdit", "NotebookEdit", "Bash"])
    func eachWriteToolIsAWriteCall(tool: String) {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.hook(.preToolUse(tool: tool), id: "toolu_1")
        #expect(s.tracker.hadWriteCall)
    }

    @Test func permissionRequestOfAWriteToolIsAWriteCall() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.hook(.permissionRequest(tool: "Write"))
        #expect(s.tracker.hadWriteCall)
    }

    @Test func writeCallStaysAfterStopAndLaterTurns() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.hook(.preToolUse(tool: "Edit"), id: "toolu_1")
        s.hook(.stop(lastAssistantMessage: "Done."))
        s.hook(.userPromptSubmit)
        s.hook(.preToolUse(tool: "Read"), id: "toolu_2")
        s.hook(.stop(lastAssistantMessage: nil))
        #expect(s.tracker.hadWriteCall)
    }

    @Test func writeCallWithAnOlderStampStillCounts() {
        var s = Session()
        s.hook(.userPromptSubmit, stamp: 10)
        s.hook(.preToolUse(tool: "Write"), stamp: 5)
        #expect(s.tracker.hadWriteCall)
        #expect(s.tracker.lastTool == nil)
    }

    @Test func writeCallAfterExitIsIgnored() {
        var s = Session()
        s.tracker.processExited(.exited(0))
        s.hook(.preToolUse(tool: "Bash"), id: "toolu_1")
        #expect(!s.tracker.hadWriteCall)
    }

    @Test func lastToolAfterAStopExitDuringABashCallIsThatCall() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.hook(.preToolUse(tool: "Read", summary: "a.swift"), id: "toolu_1")
        s.hook(.postToolUse(tool: "Read"), id: "toolu_1")
        s.hook(.preToolUse(tool: "Bash", summary: "make"), id: "toolu_2")
        s.tracker.requestStop()
        s.tracker.processExited(.exited(143))
        #expect(s.tracker.lastTool == .tool(name: "Bash", summary: "make"))
        #expect(s.tracker.lastActivity == nil)
    }

    @Test func lastToolAfterARateLimitStopFailureIsTheEdit() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.hook(.preToolUse(tool: "Edit", summary: "main.swift"), id: "toolu_1")
        s.hook(.postToolUse(tool: "Edit"), id: "toolu_1")
        s.hook(.stopFailure(.rateLimit, details: "429"))
        #expect(s.tracker.lastTool == .tool(name: "Edit", summary: "main.swift"))
        #expect(s.tracker.lastActivity == nil)
        s.tracker.processExited(.exited(0))
        #expect(s.tracker.lastTool == .tool(name: "Edit", summary: "main.swift"))
    }

    @Test func lastToolIsKeptWhenTheProbeEndsACutTurn() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.hook(.preToolUse(tool: "Bash", summary: "make"), id: "toolu_1")
        s.activity(.idle, secondsLater: 4)
        #expect(s.status == .done)
        #expect(s.tracker.lastTool == .tool(name: "Bash", summary: "make"))
    }

    @Test func lastToolIsNilAfterStop() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.hook(.preToolUse(tool: "Bash", summary: "make"), id: "toolu_1")
        s.hook(.stop(lastAssistantMessage: "Built."))
        #expect(s.tracker.lastTool == nil)
    }

    @Test func promptResetsTheLastTool() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.hook(.preToolUse(tool: "Edit", summary: "a.swift"), id: "toolu_1")
        s.hook(.stopFailure(.rateLimit, details: nil))
        s.hook(.userPromptSubmit)
        #expect(s.tracker.lastTool == nil)
    }

    @Test func questionDoesNotSetTheLastTool() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.hook(.preToolUse(tool: "Grep", summary: "TODO"), id: "toolu_1")
        s.hook(.preToolUse(tool: "AskUserQuestion", summary: "Which one?"), id: "toolu_2")
        #expect(s.tracker.lastTool == .tool(name: "Grep", summary: "TODO"))
    }

    @Test func lastAnswerIsKeptThroughAStopExitAtIdleAndReplacedByTheNextStop() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.hook(.stop(lastAssistantMessage: "\nFirst answer.\nMore."))
        #expect(s.tracker.lastAnswer == "First answer.")
        s.hook(.userPromptSubmit)
        #expect(s.tracker.lastAnswer == "First answer.")
        s.hook(.stop(lastAssistantMessage: "Second answer."))
        #expect(s.tracker.lastAnswer == "Second answer.")
        s.tracker.requestStop()
        s.tracker.processExited(.exited(143))
        #expect(s.tracker.lastAnswer == "Second answer.")
        #expect(s.tracker.lastActivity == nil)
    }

    @Test func lastAnswerIsNilBeforeAnyStop() {
        var s = Session()
        s.hook(.userPromptSubmit)
        #expect(s.tracker.lastAnswer == nil)
    }

    @Test func stopWhileRunningIsStoppedDuringTurn() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.tracker.requestStop()
        s.tracker.processExited(.exited(143))
        #expect(s.tracker.stoppedDuringTurn)
    }

    @Test func stopWhileWaitingIsStoppedDuringTurn() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.hook(.permissionRequest(tool: "Bash"))
        #expect(s.status == .waiting(.permission(tool: "Bash")))
        s.tracker.requestStop()
        s.tracker.processExited(.signaled(15))
        #expect(s.tracker.stoppedDuringTurn)
    }

    @Test func stopAtIdleIsNotStoppedDuringTurn() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.hook(.stop(lastAssistantMessage: "Done."))
        s.tracker.requestStop()
        s.tracker.processExited(.exited(143))
        #expect(!s.tracker.stoppedDuringTurn)
        #expect(s.status == .ended)
    }

    @Test func exitWhileRunningWithoutAStopRequestIsNotStoppedDuringTurn() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.tracker.processExited(.exited(143))
        #expect(!s.tracker.stoppedDuringTurn)
    }
}

private let preClearID = "00000001-0000-4000-8000-000000000001"

private func recorded(_ json: String) throws -> HookEvent {
    try HookEvent.decode(Data(json.utf8))
}

@Suite struct ClearedConversationTests {
    @Test func clearAfterAnAnswerReportsTheEndedConversation() throws {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.now = at(5)
        s.hook(.stop(lastAssistantMessage: "First answer\nmore"))
        s.now = at(20)
        s.hook(try recorded(recordedSessionEndClear))
        #expect(s.tracker.lastClearedConversation == ClearedConversation(
            sessionID: preClearID, startedAt: start, endedAt: at(20), lastAnswer: "First answer"
        ))
        s.now = at(21)
        s.hook(try recorded(recordedSessionStartClear))
        #expect(s.tracker.conversationStartedAt == at(21))
        #expect(s.tracker.lastAnswer == "First answer")
    }

    @Test func secondConversationWithoutStopHasNoAnswer() throws {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.hook(.stop(lastAssistantMessage: "One"))
        s.now = at(10)
        s.hook(.sessionEnd(reason: "clear"))
        s.now = at(11)
        s.hook(.sessionStart(source: "clear"), session: clearedID)
        s.hook(.userPromptSubmit, session: clearedID)
        s.activity(.idle, secondsLater: 10)
        s.now = at(40)
        s.hook(.sessionEnd(reason: "clear"), session: clearedID)
        #expect(s.tracker.lastClearedConversation == ClearedConversation(
            sessionID: clearedID, startedAt: at(11), endedAt: at(40), lastAnswer: nil
        ))
    }

    @Test func lateSessionEndsKeepTheirOwnConversations() throws {
        var s = Session()
        s.hook(.userPromptSubmit, stamp: 10)
        s.hook(.stop(lastAssistantMessage: "One"), stamp: 20)
        s.now = at(10)
        s.hook(.sessionStart(source: "clear"), stamp: 31)
        s.hook(.userPromptSubmit, stamp: 40)
        s.now = at(15)
        s.hook(.sessionStart(source: "clear"), stamp: 51)
        s.now = at(16)
        s.hook(try recorded(recordedSessionEndClear), stamp: 30)
        #expect(s.tracker.lastClearedConversation == ClearedConversation(
            sessionID: preClearID, startedAt: start, endedAt: at(10), lastAnswer: "One"
        ))
        s.hook(.stop(lastAssistantMessage: "Two"), stamp: 45)
        s.now = at(17)
        s.hook(.sessionEnd(reason: "clear"), stamp: 50)
        #expect(s.tracker.lastClearedConversation == ClearedConversation(
            sessionID: token, startedAt: at(10), endedAt: at(15), lastAnswer: "Two"
        ))
        #expect(s.tracker.conversationStartedAt == at(15))
    }

    @Test func otherReasonsAndSourcesKeepTheConversation() throws {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.now = at(5)
        s.hook(.sessionStart(source: "resume"))
        s.hook(.sessionStart(source: "compact"))
        s.hook(.sessionEnd(reason: "resume"))
        #expect(s.tracker.lastClearedConversation == nil)
        #expect(s.tracker.conversationStartedAt == start)
    }

    @Test func clearAfterTheExitChangesNothing() throws {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.tracker.processExited(.exited(0), now: at(3))
        s.now = at(4)
        s.hook(try recorded(recordedSessionEndClear))
        s.hook(try recorded(recordedSessionStartClear))
        #expect(s.tracker.lastClearedConversation == nil)
        #expect(s.tracker.conversationStartedAt == start)
    }

    @Test func resumedLaunchStartsItsConversationAtTheLaunch() {
        let tracker = SessionStatusTracker(launchToken: token, resumedSessionID: resumedID, now: at(7))
        #expect(tracker.conversationStartedAt == at(7))
    }
}

@Suite struct EndedStatusTests {
    @Test func stopHookWithALiveProcessIsDone() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.hook(.stop(lastAssistantMessage: "All green."))
        #expect(s.status == .done)
        #expect(s.tracker.processRunning)
        #expect(s.tracker.endedBy == nil)
    }

    @Test func cleanExitAfterAStopHookEndsAndKeepsTheAnswer() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.hook(.stop(lastAssistantMessage: "All green."))
        s.tracker.processExited(.exited(0), now: start.addingTimeInterval(9))
        #expect(s.status == .ended)
        #expect(s.tracker.endedBy == .process)
        #expect(s.tracker.statusSince == start.addingTimeInterval(9))
        #expect(s.tracker.lastActivity == .answer("All green."))
        #expect(!s.tracker.stoppedDuringTurn)
    }

    @Test func stopMidTurnEndsAndMarksTheCutTurn() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.tracker.requestStop()
        s.tracker.processExited(.exited(143))
        #expect(s.status == .ended)
        #expect(s.tracker.endedBy == .stop)
        #expect(s.tracker.stoppedDuringTurn)
    }

    @Test func relaunchAtIdleEnds() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.hook(.stop(lastAssistantMessage: "Done."))
        s.tracker.requestRelaunch()
        s.tracker.processExited(.exited(0))
        #expect(s.status == .ended)
        #expect(s.tracker.endedBy == .relaunch)
    }

    @Test func pauseIsPausedNotEnded() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.hook(.stop(lastAssistantMessage: "Done."))
        s.tracker.requestPause()
        s.tracker.pauseTerminationSent()
        s.tracker.processExited(.exited(0))
        #expect(s.status == .paused)
        #expect(s.tracker.endedBy == .pause)
    }

    @Test func exitOneIsAnErrorNotEnded() {
        var s = Session()
        s.hook(.userPromptSubmit)
        s.hook(.stop(lastAssistantMessage: "Done."))
        s.tracker.processExited(.exited(1))
        #expect(s.status == .error(.exited(1)))
        #expect(s.tracker.endedBy == .process)
    }

    @Test func endedIgnoresLaterProbesAndSnapshots() {
        var s = Session()
        s.tracker.processExited(.exited(0))
        s.activity(.busy, secondsLater: 10)
        s.activity(.waiting, secondsLater: 10)
        s.snapshot(snapshot(fiveHour: window(100, resetsIn: 3_600)))
        #expect(s.status == .ended)
        #expect(!s.tracker.pauseDue)
    }
}
