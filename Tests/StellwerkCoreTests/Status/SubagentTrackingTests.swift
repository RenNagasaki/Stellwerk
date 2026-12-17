import Foundation
import Testing
@testable import StellwerkCore

private let token = "00000000-0000-4000-8000-0000000000bb"
private let start = Date(timeIntervalSince1970: 1_800_000_000)
private let subagent = "a6445490118c0b50a"

private struct Run {
    var tracker = SessionStatusTracker(launchToken: token, now: start)
    var now = start
    var stamp: UInt64 = 1_000

    var status: SessionStatus { tracker.status }

    mutating func hook(_ kind: HookEvent.Kind, id: String? = nil, agent: String? = nil, type: String? = nil,
                       tasks: [BackgroundTask]? = nil) {
        hook(HookEvent(sessionID: token, cwd: nil, permissionMode: nil, kind: kind, toolUseID: id,
                       agentID: agent, agentType: type, backgroundTasks: tasks))
    }

    mutating func hook(_ event: HookEvent) {
        stamp += 1
        tracker.apply(.hook(event, Stamp(nanoseconds: stamp)), now: now)
    }

    mutating func recorded(_ json: String) throws {
        hook(try HookEvent.decode(Data(json.utf8)))
    }

    mutating func probe(_ status: AgentStatus, secondsLater: TimeInterval) {
        now = now.addingTimeInterval(secondsLater)
        tracker.apply(.activity(status), now: now)
    }

    mutating func later(_ seconds: TimeInterval) {
        now = now.addingTimeInterval(seconds)
    }

    /// The recorded order around a background subagent: Agent call, SubagentStart, main Stop (docs/m0-spike.md).
    mutating func backgroundSubagentAfterStop() throws {
        hook(.userPromptSubmit)
        hook(.preToolUse(tool: "Agent"), id: "toolu_agent")
        try recorded(recordedSubagentStart)
        hook(.postToolUse(tool: "Agent"), id: "toolu_agent")
        try recorded(recordedStopWithSubagent)
    }
}

private func task(_ id: String, _ kind: BackgroundTask.Kind, type: String? = nil,
                  status: String = "running") -> BackgroundTask {
    BackgroundTask(id: id, kind: kind, status: status, agentType: type)
}

@Suite struct SubagentTrackingTests {
    // MARK: Working

    @Test func runningIsWorkingAndAFinishedTurnIsNot() {
        var r = Run()
        #expect(!r.tracker.isWorking)
        r.hook(.userPromptSubmit)
        #expect(r.tracker.isWorking)
        r.hook(.stop(lastAssistantMessage: "ok"), tasks: [])
        #expect(!r.tracker.isWorking)
    }

    @Test func waitingWithoutSubagentIsNotWorking() {
        var r = Run()
        r.hook(.userPromptSubmit)
        r.hook(.permissionRequest(tool: "Bash"))
        #expect(r.status == .waiting(.permission(tool: "Bash")))
        #expect(!r.tracker.isWorking)
    }

    @Test func backgroundSubagentKeepsADoneSessionWorking() throws {
        var r = Run()
        try r.backgroundSubagentAfterStop()
        #expect(r.status == .done)
        #expect(r.tracker.lastActivity == .answer("started"))
        #expect(r.tracker.runningSubagents == [subagent])
        #expect(r.tracker.isWorking)
    }

    @Test func internalAgentStopKeepsTheListedSubagentAndNeverCountsItself() throws {
        var r = Run()
        try r.backgroundSubagentAfterStop()
        try r.recorded(recordedSubagentStopInternal)
        #expect(r.tracker.runningSubagents == [subagent])
        #expect(r.status == .done)
    }

    @Test func subagentWaitingOnItsOwnShellStaysWorking() throws {
        var r = Run()
        try r.backgroundSubagentAfterStop()
        try r.recorded(recordedSubagentStopWaiting)
        #expect(r.tracker.runningSubagents == [subagent])
        #expect(r.tracker.isWorking)
    }

    @Test func emptyListOfTheLastStopEndsWorking() throws {
        var r = Run()
        try r.backgroundSubagentAfterStop()
        r.hook(.userPromptSubmit)
        try r.recorded(recordedStopAfterSubagent)
        #expect(r.tracker.runningSubagents.isEmpty)
        #expect(r.status == .done)
        #expect(!r.tracker.isWorking)
    }

    @Test func subagentStopOfTheLastSubagentEndsWorking() throws {
        var r = Run()
        try r.backgroundSubagentAfterStop()
        r.hook(.subagentStop, agent: subagent, type: "general-purpose", tasks: [])
        #expect(r.tracker.runningSubagents.isEmpty)
        #expect(!r.tracker.isWorking)
    }

    @Test func subagentStopWithoutListRemovesOnlyItsOwnID() {
        var r = Run()
        r.hook(.subagentStart, agent: "a1", type: "general-purpose")
        r.hook(.subagentStart, agent: "a2", type: "Explore")
        r.hook(.subagentStop, agent: "a1", type: "general-purpose")
        #expect(r.tracker.runningSubagents == ["a2"])
    }

    @Test func theListReplacesTheSetAndStartAddsUntilTheNextList() {
        var r = Run()
        r.hook(.subagentStart, agent: "a1", type: "general-purpose")
        r.hook(.stop(lastAssistantMessage: nil), tasks: [
            task("a2", .subagent, type: "Explore"),
            task("a3", .subagent, type: "Explore", status: "completed"),
            task("i1", .subagent, type: ""),
            task("s1", .shell),
        ])
        #expect(r.tracker.runningSubagents == ["a2"])
        r.hook(.subagentStart, agent: "a4", type: "Plan")
        #expect(r.tracker.runningSubagents == ["a2", "a4"])
    }

    @Test func internalAgentStartNeverCounts() {
        var r = Run()
        r.hook(.subagentStart, agent: "i1", type: "")
        r.hook(.subagentStart, agent: "i2")
        #expect(r.tracker.runningSubagents.isEmpty)
        #expect(!r.tracker.isWorking)
    }

    @Test func runningSubagentPlusRunningSessionAreBothWorking() throws {
        var idle = Run()
        try idle.backgroundSubagentAfterStop()
        var running = Run()
        running.hook(.userPromptSubmit)
        #expect([idle.tracker, running.tracker].filter(\.isWorking).count == 2)
    }

    @Test(arguments: ["clear", "resume"])
    func sessionStartClearOrResumeClearsSubagents(source: String) throws {
        var r = Run()
        try r.backgroundSubagentAfterStop()
        r.hook(.sessionStart(source: source))
        #expect(r.tracker.runningSubagents.isEmpty)
        #expect(!r.tracker.isWorking)
    }

    @Test func sessionStartCompactKeepsSubagents() throws {
        var r = Run()
        try r.backgroundSubagentAfterStop()
        r.hook(.sessionStart(source: "compact"))
        #expect(r.tracker.runningSubagents == [subagent])
    }

    @Test func sessionEndClearsSubagents() throws {
        var r = Run()
        try r.backgroundSubagentAfterStop()
        r.hook(.sessionEnd(reason: "prompt_input_exit"))
        #expect(r.tracker.runningSubagents.isEmpty)
    }

    @Test func processExitClearsSubagents() throws {
        var r = Run()
        try r.backgroundSubagentAfterStop()
        r.tracker.processExited(.exited(0), now: r.now)
        #expect(r.tracker.runningSubagents.isEmpty)
        #expect(r.tracker.lastProbe == nil)
        #expect(!r.tracker.isWorking)
    }

    @Test func taskNotificationPromptStartsATurnAndKeepsSubagents() throws {
        var r = Run()
        try r.backgroundSubagentAfterStop()
        r.hook(.userPromptSubmit)
        #expect(r.status == .running)
        #expect(r.tracker.runningSubagents == [subagent])
    }

    // MARK: Activity probe

    @Test func busyProbeWithABackgroundSubagentKeepsDone() throws {
        var r = Run()
        try r.backgroundSubagentAfterStop()
        r.probe(.busy, secondsLater: 5)
        #expect(r.status == .done)
        #expect(r.tracker.lastProbe == .busy)
        #expect(r.tracker.isWorking)
    }

    @Test func busyProbeWithOnlyABackgroundShellKeepsDoneButCountsAsWorking() {
        var r = Run()
        r.hook(.userPromptSubmit)
        r.hook(.stop(lastAssistantMessage: "started"), tasks: [task("b1", .shell)])
        #expect(!r.tracker.isWorking)
        r.probe(.busy, secondsLater: 5)
        #expect(r.status == .done)
        #expect(r.tracker.isWorking)
    }

    @Test func busyProbeWithoutBackgroundTasksStillStartsATurn() {
        var r = Run()
        r.hook(.userPromptSubmit)
        r.hook(.stop(lastAssistantMessage: "ok"), tasks: [])
        r.probe(.busy, secondsLater: 5)
        #expect(r.status == .running)
    }

    @Test func idleProbeAfterTheLastHookClearsSubagents() throws {
        var r = Run()
        try r.backgroundSubagentAfterStop()
        r.probe(.idle, secondsLater: 5)
        #expect(r.tracker.runningSubagents.isEmpty)
        #expect(r.status == .done)
        #expect(!r.tracker.isWorking)
    }

    @Test func probeInsideTheQuietPeriodIsIgnored() throws {
        var r = Run()
        try r.backgroundSubagentAfterStop()
        r.probe(.idle, secondsLater: 2.9)
        #expect(r.tracker.runningSubagents == [subagent])
        #expect(r.tracker.lastProbe == nil)
    }

    @Test func aHookResetsTheLastProbe() {
        var r = Run()
        r.hook(.stop(lastAssistantMessage: nil), tasks: [task("b1", .shell)])
        r.probe(.busy, secondsLater: 5)
        #expect(r.tracker.isWorking)
        r.hook(.stop(lastAssistantMessage: nil), tasks: [])
        #expect(r.tracker.lastProbe == nil)
        #expect(!r.tracker.isWorking)
    }

    // MARK: Subagent hooks

    @Test func subagentToolHookAfterStopKeepsDone() throws {
        var r = Run()
        try r.backgroundSubagentAfterStop()
        let since = r.tracker.statusSince
        r.later(1)
        try r.recorded(recordedSubagentPreToolUseBash)
        r.hook(.postToolUse(tool: "Bash"), id: "toolu_012FnSu5TFkd11AvxvF7XCr9", agent: subagent,
               type: "general-purpose")
        #expect(r.status == .done)
        #expect(r.tracker.statusSince == since)
        #expect(r.tracker.lastActivity == .answer("started"))
        #expect(r.tracker.lastTool == nil)
    }

    @Test func subagentPermissionAfterStopWaitsAndReturnsToDone() throws {
        var r = Run()
        try r.backgroundSubagentAfterStop()
        r.hook(.preToolUse(tool: "Bash", summary: "rm -rf build"), id: "toolu_s1", agent: subagent,
               type: "general-purpose")
        r.hook(.permissionRequest(tool: "Bash", summary: "rm -rf build"), agent: subagent, type: "general-purpose")
        #expect(r.status == .waiting(.permission(tool: "Bash")))
        #expect(r.tracker.lastActivity == .waiting(.permission(tool: "Bash"), summary: "rm -rf build"))
        r.later(4)
        r.hook(.postToolUse(tool: "Bash"), id: "toolu_s1", agent: subagent, type: "general-purpose")
        #expect(r.status == .done)
        #expect(r.tracker.lastActivity == .answer("started"))
        #expect(r.tracker.waitingSince == nil)
        #expect(r.tracker.endedSubagentWait)
        r.hook(.userPromptSubmit)
        #expect(r.status == .running)
        #expect(!r.tracker.endedSubagentWait)
    }

    @Test func subagentQuestionAfterStopWaitsAndReturnsToDone() {
        var r = Run()
        r.hook(.stop(lastAssistantMessage: "started"), tasks: [task(subagent, .subagent, type: "general-purpose")])
        r.hook(.preToolUse(tool: "AskUserQuestion"), id: "toolu_q", agent: subagent, type: "general-purpose")
        #expect(r.status == .waiting(.question))
        r.hook(.postToolUseFailure(tool: "AskUserQuestion", error: "", isInterrupt: false), id: "toolu_q",
               agent: subagent, type: "general-purpose")
        #expect(r.status == .done)
    }

    @Test func subagentPermissionDuringALimitReturnsToTheLimit() {
        var r = Run()
        r.hook(.userPromptSubmit)
        r.hook(.stopFailure(.rateLimit, details: nil))
        #expect(r.status == .limit(resetsAt: nil))
        r.hook(.permissionRequest(tool: "Bash"), agent: subagent, type: "general-purpose")
        #expect(r.status == .waiting(.permission(tool: "Bash")))
        r.hook(.postToolUse(tool: "Bash"), agent: subagent, type: "general-purpose")
        #expect(r.status == .limit(resetsAt: nil))
        #expect(r.tracker.limitInterruptedTurn)
    }

    @Test func answeredSubagentWaitReportedByTheProbeReturnsToDone() throws {
        var r = Run()
        try r.backgroundSubagentAfterStop()
        r.hook(.permissionRequest(tool: "Bash"), agent: subagent, type: "general-purpose")
        r.probe(.busy, secondsLater: 5)
        #expect(r.status == .done)
        #expect(r.tracker.lastActivity == .answer("started"))
    }

    @Test func openSubagentDialogReportedByTheProbeWaitsAndReturnsToDone() throws {
        var r = Run()
        try r.backgroundSubagentAfterStop()
        r.probe(.waiting, secondsLater: 5)
        #expect(r.status == .waiting(.permission(tool: nil)))
        r.probe(.busy, secondsLater: 5)
        #expect(r.status == .done)
        #expect(r.tracker.lastActivity == .answer("started"))
    }

    @Test func subagentWaitDuringARunningTurnReturnsToRunning() {
        var r = Run()
        r.hook(.userPromptSubmit)
        r.hook(.preToolUse(tool: "Agent"), id: "toolu_agent")
        r.hook(.preToolUse(tool: "Bash"), id: "toolu_s1", agent: subagent, type: "general-purpose")
        r.hook(.permissionRequest(tool: "Bash"), agent: subagent, type: "general-purpose")
        #expect(r.status == .waiting(.permission(tool: "Bash")))
        r.hook(.postToolUse(tool: "Bash"), id: "toolu_s1", agent: subagent, type: "general-purpose")
        #expect(r.status == .running)
    }

    @Test func mainPromptDuringASubagentWaitStartsANormalTurn() {
        var r = Run()
        r.hook(.stop(lastAssistantMessage: "started"), tasks: [task(subagent, .subagent, type: "general-purpose")])
        r.hook(.permissionRequest(tool: "Bash"), agent: subagent, type: "general-purpose")
        r.hook(.userPromptSubmit)
        #expect(r.status == .running)
        r.hook(.stop(lastAssistantMessage: "next"), tasks: [])
        #expect(r.status == .done)
        #expect(r.tracker.lastActivity == .answer("next"))
    }

    @Test func subagentElicitationAfterStopWaitsUntilTheProbeIsIdle() {
        var r = Run()
        r.hook(.stop(lastAssistantMessage: "started"), tasks: [task(subagent, .subagent, type: "general-purpose")])
        r.hook(.notification(.elicitationDialog, message: "Input needed"), agent: subagent, type: "general-purpose")
        #expect(r.status == .waiting(.elicitation))
        r.probe(.busy, secondsLater: 5)
        #expect(r.status == .waiting(.elicitation))
        r.probe(.idle, secondsLater: 5)
        #expect(r.status == .done)
        #expect(r.tracker.lastActivity == .answer("started"))
    }

    @Test func subagentPromptOrStopHookNeverMovesTheMainStatus() {
        var r = Run()
        r.hook(.stop(lastAssistantMessage: "started"), tasks: [task(subagent, .subagent, type: "general-purpose")])
        r.hook(.userPromptSubmit, agent: subagent, type: "general-purpose")
        r.hook(.preCompact(trigger: "auto"), agent: subagent, type: "general-purpose")
        #expect(r.status == .done)
        #expect(r.tracker.runningSubagents == [subagent])
    }

    // MARK: Dormant

    @Test func dormantPausedIgnoresHooksAndProbes() {
        let since = start.addingTimeInterval(-600)
        var tracker = SessionStatusTracker(launchToken: token, resumedSessionID: "res-1", now: since, dormant: .paused)
        #expect(tracker.status == .paused)
        #expect(tracker.statusSince == since)
        #expect(tracker.currentSessionID == "res-1")
        #expect(!tracker.processRunning)
        #expect(tracker.dormant == .paused)
        tracker.apply(.activity(.busy), now: start)
        tracker.apply(.hook(HookEvent(sessionID: "x", cwd: nil, permissionMode: nil, kind: .userPromptSubmit),
                            Stamp(nanoseconds: 5)), now: start)
        #expect(tracker.status == .paused)
        #expect(tracker.lastProbe == nil)
        #expect(!tracker.isWorking)
        #expect(!tracker.pauseDue)
    }

    @Test func dormantLimitKeepsItsResetAndTheInterruptedTurn() {
        let reset = start.addingTimeInterval(1800)
        var tracker = SessionStatusTracker(launchToken: token, now: start, dormant: .limit(resetsAt: reset))
        #expect(tracker.status == .limit(resetsAt: reset))
        #expect(tracker.limitInterruptedTurn)
        tracker.apply(.activity(.idle), now: start.addingTimeInterval(10))
        tracker.processExited(.exited(1), now: start.addingTimeInterval(10))
        #expect(tracker.status == .limit(resetsAt: reset))
        #expect(tracker.statusSince == start)
        #expect(tracker.endedBy == nil)
    }

    @Test func dormantEndedStaysEndedAndAPauseRequestIsIgnored() {
        var tracker = SessionStatusTracker(launchToken: token, now: start, dormant: .ended)
        tracker.requestPause()
        #expect(tracker.status == .ended)
        #expect(!tracker.pausePending)
        #expect(!tracker.limitInterruptedTurn)
        #expect(tracker.currentSessionID == token)
    }

    @Test func aLaunchedTrackerIsNotDormant() {
        #expect(SessionStatusTracker(launchToken: token, now: start).dormant == nil)
    }

    @Test func routerRegistersADormantTrackerAndDropsItsMessagesStatusWise() {
        var router = SessionRouter()
        router.register(token: token, resumedSessionID: "res-1", now: start, dormant: .ended)
        let event = HookEvent(sessionID: "res-1", cwd: nil, permissionMode: nil, kind: .userPromptSubmit)
        let routed = router.route(RoutedMessage(token: token, input: .hook(event, Stamp(nanoseconds: 1))), now: start)
        #expect(routed)
        #expect(router[token]?.status == .ended)
        #expect(router[token]?.dormant == .ended)
        #expect(router[token]?.currentSessionID == "res-1")
    }
}
