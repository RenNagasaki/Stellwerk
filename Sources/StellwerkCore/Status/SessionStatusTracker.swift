import Foundation

/// A conversation that `/clear` ended inside a running launch.
public struct ClearedConversation: Equatable, Sendable {
    /// The `SessionEnd` hook's `session_id`: the id before the clear.
    public let sessionID: String
    public let startedAt: Date
    /// The arrival of `SessionEnd`, at the latest the start of the next conversation.
    public let endedAt: Date
    /// First line of the last `Stop` answer of this conversation.
    public let lastAnswer: String?

    public init(sessionID: String, startedAt: Date, endedAt: Date, lastAnswer: String?) {
        self.sessionID = sessionID
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.lastAnswer = lastAnswer
    }
}

/// Derives the status of one launched `claude` process from its hooks, status line snapshots, activity probes
/// and process exit. Rules and their evidence: docs/m0-spike.md and the M1 plan's "Status tracker".
public struct SessionStatusTracker: Equatable, Sendable {
    /// Activity probes lag behind hooks; a probe this close to the last hook may describe an older state.
    public static let activityQuietPeriod: TimeInterval = 3
    public static let maxAnswerCharacters = 200

    public private(set) var status: SessionStatus = .done {
        didSet {
            guard status != oldValue else { return }
            endedSubagentWait = false
            statusSince = eventTime
            if !status.isWaiting {
                waitingSince = nil
            } else if !oldValue.isWaiting {
                waitingSince = eventTime
            }
        }
    }
    public private(set) var statusSince: Date
    /// The last status change returned from a subagent's dialog to the status before it.
    public private(set) var endedSubagentWait = false
    public private(set) var lastActivity: SessionActivity?
    public private(set) var processRunning = true
    public private(set) var currentSessionID: String
    public private(set) var endReason: String?
    public private(set) var lastStamp: Stamp?
    public private(set) var lastHookAt: Date?
    public private(set) var latestSnapshot: StatusLineSnapshot?
    /// A `SessionStart` hook arrived in this launch.
    public private(set) var sawSessionStart = false
    /// Claude session ids that got a prompt in this launch, each as current at that moment.
    public private(set) var promptedSessionIDs: Set<String> = []
    public private(set) var turnStartedAt: Date?
    /// When the status entered `waiting`; kept while it moves between waiting reasons.
    public private(set) var waitingSince: Date?
    /// The process ends once the turn is over (the controller sends the SIGTERM).
    public private(set) var pausePending = false
    public private(set) var endedBy: EndCause?
    /// The turn ended by a usage limit instead of a `Stop` hook, so continuing it makes sense after the reset.
    public private(set) var limitInterruptedTurn = false
    /// A write tool was called or asked for in this launch.
    public private(set) var hadWriteCall = false
    /// The last non-question tool of the current turn; kept when the turn is cut, cleared by `Stop` and a prompt.
    public private(set) var lastTool: SessionActivity?
    /// First non-empty line of the last `Stop` answer; kept until the next `Stop`.
    public private(set) var lastAnswer: String?
    /// The process ended by a requested stop while a turn was running or waiting.
    public private(set) var stoppedDuringTurn = false
    /// Set by each `SessionEnd` `reason=clear` while the process runs.
    public private(set) var lastClearedConversation: ClearedConversation?
    /// Ids of the subagents that run: those of the last `background_tasks` list of `Stop`/`SubagentStop`, plus
    /// every `SubagentStart` since. Internal agents (empty `agent_type`) never count.
    public private(set) var runningSubagents: Set<String> = []
    /// The last activity probe result that arrived after the last hook; a hook resets it.
    public private(set) var lastProbe: AgentStatus?
    /// Set for a tracker of a restored row that has no launch yet.
    public let dormant: DormantStatus?

    /// The process runs and a turn or a subagent is under way.
    public var isWorking: Bool {
        guard processRunning else { return false }
        return status == .running || !runningSubagents.isEmpty || lastProbe == .busy
    }

    /// The start of the current conversation: the launch, or the newest `SessionStart` `source=clear`.
    public var conversationStartedAt: Date { conversations[conversations.count - 1].startedAt }

    public var pauseDue: Bool {
        guard pausePending, processRunning else { return false }
        switch status {
        case .done, .limit, .error: return true
        case .running, .waiting, .paused, .ended: return false
        }
    }

    private var latestSnapshotStamp: Stamp?
    private var eventTime: Date
    private var pauseTerminated = false
    private var relaunchRequested = false
    private var stopRequested = false
    private var turnExhaustedReset: Date?
    private var openCalls: [OpenCall] = []
    private var pendingWaits: [PendingWait] = []
    private var turnLastTool: SessionActivity?
    /// The last `background_tasks` list had a running shell or monitor.
    private var otherBackgroundTasksRunning = false
    /// The status a subagent's wait interrupted while no main turn ran; it returns when the wait ends.
    private var beforeSubagentWait: SavedStatus?

    private struct SavedStatus: Equatable, Sendable {
        let status: SessionStatus
        let activity: SessionActivity?
    }

    private var backgroundRunning: Bool { !runningSubagents.isEmpty || otherBackgroundTasksRunning }

    private var mainTurnOpen: Bool {
        switch status {
        case .running: true
        case .waiting: beforeSubagentWait == nil
        case .done, .ended, .paused, .error, .limit: false
        }
    }
    /// Ordered by start stamp; the first one starts with the launch.
    private var conversations: [Conversation]

    private struct Conversation: Equatable, Sendable {
        /// nil for the launch's first conversation, which starts before every hook.
        let startStamp: Stamp?
        let startedAt: Date
        var answer: String?
    }

    private struct OpenCall: Equatable, Sendable {
        let id: String
        let tool: String
    }

    private struct PendingWait: Equatable, Sendable {
        let key: String
        let reason: WaitReason
        let summary: String?

        var activity: SessionActivity { .waiting(reason, summary: summary) }
    }

    public init(launchToken: String, resumedSessionID: String? = nil, now: Date = Date()) {
        currentSessionID = resumedSessionID ?? launchToken
        statusSince = now
        eventTime = now
        conversations = [Conversation(startStamp: nil, startedAt: now, answer: nil)]
        dormant = nil
    }

    /// A restored row without a process: it keeps the given status until its first launch replaces the tracker.
    public init(launchToken: String, resumedSessionID: String? = nil, now: Date = Date(), dormant: DormantStatus) {
        currentSessionID = resumedSessionID ?? launchToken
        statusSince = now
        eventTime = now
        conversations = [Conversation(startStamp: nil, startedAt: now, answer: nil)]
        self.dormant = dormant
        processRunning = false
        switch dormant {
        case .paused:
            status = .paused
        case let .limit(resetsAt):
            status = .limit(resetsAt: resetsAt)
            limitInterruptedTurn = true
        case .ended:
            status = .ended
        }
    }

    public mutating func apply(_ input: TrackerInput, now: Date) {
        eventTime = now
        switch input {
        case let .hook(event, stamp): applyHook(event, stamp: stamp, now: now)
        case let .statusLine(snapshot, stamp): applySnapshot(snapshot, stamp: stamp, now: now)
        case let .activity(activity): applyActivity(activity, now: now)
        }
    }

    public mutating func requestPause() {
        guard processRunning, !relaunchRequested, !stopRequested else { return }
        pausePending = true
    }

    public mutating func cancelPause() {
        pausePending = false
    }

    /// The controller calls this right before it sends the SIGTERM of a pause.
    public mutating func pauseTerminationSent() {
        guard pausePending, processRunning else { return }
        pauseTerminated = true
    }

    /// The next process exit, with any code or signal, ends this launch for the next one.
    public mutating func requestRelaunch() {
        guard processRunning else { return }
        relaunchRequested = true
        pausePending = false
    }

    /// The next process exit, with any code or signal, is the end the user asked for.
    public mutating func requestStop() {
        stopRequested = true
        pausePending = false
    }

    public mutating func processExited(_ exit: ProcessExit, now: Date = Date()) {
        guard processRunning else { return }
        eventTime = now
        processRunning = false
        pausePending = false
        clearTurn()
        clearLimitInterruption()
        clearSubagents()
        lastProbe = nil
        if stopRequested {
            switch status {
            case .running, .waiting: stoppedDuringTurn = true
            case .done, .limit, .error, .paused, .ended: break
            }
            endedBy = .stop
            status = .ended
            lastActivity = nil
            return
        }
        if relaunchRequested {
            endedBy = .relaunch
            status = .ended
            return
        }
        if pauseTerminated {
            endedBy = .pause
            status = .paused
            return
        }
        endedBy = .process
        switch exit {
        case .exited(0):
            status = .ended
        case let .exited(code):
            status = .error(.exited(code))
            lastActivity = .failure(.exited(code), text: nil)
        case let .signaled(signal):
            status = .error(.signaled(signal))
            lastActivity = .failure(.signaled(signal), text: nil)
        }
    }

    private mutating func applyHook(_ event: HookEvent, stamp: Stamp, now: Date) {
        lastHookAt = now
        lastProbe = nil
        if case let .sessionEnd(reason) = event.kind {
            endReason = reason
        }
        guard processRunning else { return }
        if case .sessionStart = event.kind {
            sawSessionStart = true
        }
        // Conversations are kept by stamp, so a hook that arrives late still lands in its conversation.
        switch event.kind {
        case .sessionStart(source: "clear"):
            startConversation(stamp: stamp, now: now)
        case .sessionEnd(reason: "clear"):
            endConversation(sessionID: event.sessionID, stamp: stamp, now: now)
        case let .stop(message):
            conversations[conversationIndex(at: stamp)].answer = message.flatMap(Self.answer(from:))
        default:
            break
        }
        // A write that arrives out of order still happened.
        switch event.kind {
        case let .preToolUse(tool, _), let .permissionRequest(tool, _):
            if WriteTools.names.contains(tool) { hadWriteCall = true }
        default:
            break
        }
        if let lastStamp, stamp < lastStamp { return }
        lastStamp = stamp

        if event.agentID != nil, !mainTurnOpen, applySubagentHookOutsideTurn(event) { return }

        switch event.kind {
        case let .sessionStart(source):
            currentSessionID = event.sessionID
            if source == "clear" || source == "resume" { clearSubagents() }
        case .userPromptSubmit:
            clearTurn()
            clearLimitInterruption()
            promptedSessionIDs.insert(currentSessionID)
            turnStartedAt = now
            status = .running
            lastActivity = nil
            lastTool = nil
        case let .preToolUse(tool, summary):
            if let id = event.toolUseID {
                openCalls.append(OpenCall(id: id, tool: tool))
            }
            if tool == Self.questionTool {
                addWait(key: event.toolUseID ?? tool, reason: .question, summary: summary)
            } else {
                turnLastTool = .tool(name: tool, summary: summary)
                lastTool = turnLastTool
            }
            settleAfterToolEvent()
        case let .permissionRequest(tool, summary):
            let key = event.toolUseID ?? openCalls.last(where: { $0.tool == tool })?.id ?? tool
            // Claude Code asks permission for its own question tool right after the PreToolUse (M2 T0).
            let reason: WaitReason = tool == Self.questionTool ? .question : .permission(tool: tool)
            addWait(key: key, reason: reason, summary: summary)
            settleAfterToolEvent()
        case let .postToolUse(tool), let .postToolUseFailure(tool, _, _):
            finishCall(id: event.toolUseID, tool: tool)
            settleAfterToolEvent()
        case let .notification(type, _):
            switch type {
            case .permissionPrompt:
                if let oldest = pendingWaits.first {
                    status = .waiting(oldest.reason)
                    lastActivity = oldest.activity
                }
            case .elicitationDialog:
                if status == .running {
                    status = .waiting(.elicitation)
                    lastActivity = .waiting(.elicitation, summary: nil)
                }
            default:
                break
            }
        case .preCompact:
            status = .running
        case let .postCompact(trigger):
            if trigger == "manual" { status = .done }
        case let .stop(message):
            if let tasks = event.backgroundTasks { applyBackgroundTasks(tasks) }
            clearTurn()
            clearLimitInterruption()
            status = .done
            lastAnswer = message.flatMap(Self.answer(from:))
            lastActivity = lastAnswer.map(SessionActivity.answer)
            lastTool = nil
        case let .stopFailure(reason, details, message):
            clearTurn()
            limitInterruptedTurn = reason == .rateLimit || turnExhaustedReset != nil
            turnExhaustedReset = nil
            if reason == .rateLimit {
                status = .limit(resetsAt: nil)
                lastActivity = nil
            } else {
                let failure = SessionFailure.stopFailure(reason, details: details)
                status = .error(failure)
                lastActivity = .failure(failure, text: details ?? message)
            }
        case .subagentStart:
            if let id = event.agentID, event.agentType?.isEmpty == false {
                runningSubagents.insert(id)
            }
        case .subagentStop:
            if let tasks = event.backgroundTasks {
                applyBackgroundTasks(tasks)
            } else if let id = event.agentID {
                runningSubagents.remove(id)
            }
        case .sessionEnd:
            clearSubagents()
        // PermissionDenied and Elicitation are not subscribed; the activity probe covers them.
        case .other, .permissionDenied, .elicitation:
            break
        }
    }

    /// A subagent's hook while no main turn runs (T0: background subagents work on after the main `Stop`):
    /// it moves the status only into a wait and back. False for the kinds the main switch handles.
    private mutating func applySubagentHookOutsideTurn(_ event: HookEvent) -> Bool {
        switch event.kind {
        case .subagentStart, .subagentStop, .sessionStart, .sessionEnd:
            return false
        case let .preToolUse(tool, summary):
            if let id = event.toolUseID {
                openCalls.append(OpenCall(id: id, tool: tool))
            }
            if tool == Self.questionTool {
                addWait(key: event.toolUseID ?? tool, reason: .question, summary: summary)
            }
        case let .permissionRequest(tool, summary):
            let key = event.toolUseID ?? openCalls.last(where: { $0.tool == tool })?.id ?? tool
            let reason: WaitReason = tool == Self.questionTool ? .question : .permission(tool: tool)
            addWait(key: key, reason: reason, summary: summary)
        case let .postToolUse(tool), let .postToolUseFailure(tool, _, _):
            finishCall(id: event.toolUseID, tool: tool)
        case .notification(.elicitationDialog, _):
            addWait(key: Self.elicitationKey, reason: .elicitation, summary: nil)
        default:
            return true
        }
        settleSubagentWait()
        return true
    }

    private mutating func settleSubagentWait() {
        if let oldest = pendingWaits.first {
            if beforeSubagentWait == nil {
                beforeSubagentWait = SavedStatus(status: status, activity: lastActivity)
            }
            status = .waiting(oldest.reason)
            lastActivity = oldest.activity
        } else {
            endSubagentWait()
        }
    }

    private mutating func endSubagentWait() {
        guard let saved = beforeSubagentWait else { return }
        beforeSubagentWait = nil
        pendingWaits.removeAll()
        let changes = status != saved.status
        status = saved.status
        lastActivity = saved.activity
        if changes {
            endedSubagentWait = true
        }
    }

    private mutating func applyBackgroundTasks(_ tasks: [BackgroundTask]) {
        let running = tasks.filter(\.isRunning)
        runningSubagents = Set(running.filter { $0.kind == .subagent && $0.agentType?.isEmpty != true }.map(\.id))
        otherBackgroundTasksRunning = running.contains { $0.kind != .subagent }
    }

    private mutating func clearSubagents() {
        runningSubagents.removeAll()
        otherBackgroundTasksRunning = false
    }

    private mutating func applySnapshot(_ snapshot: StatusLineSnapshot, stamp: Stamp, now: Date) {
        guard processRunning else { return }
        if let latestSnapshotStamp, stamp < latestSnapshotStamp { return }
        latestSnapshot = snapshot
        latestSnapshotStamp = stamp

        let exhaustedResets = [snapshot.fiveHour, snapshot.sevenDay]
            .compactMap { $0 }
            .filter { $0.usedPercentage >= 100 && $0.resetsAt > now }
            .map(\.resetsAt)
        guard let reset = exhaustedResets.max() else { return }
        switch status {
        case .done, .error, .limit: status = .limit(resetsAt: reset)
        case .running, .waiting: turnExhaustedReset = max(turnExhaustedReset ?? reset, reset)
        case .paused, .ended: break
        }
    }

    private mutating func applyActivity(_ activity: AgentStatus, now: Date) {
        guard processRunning else { return }
        if let lastHookAt, now.timeIntervalSince(lastHookAt) < Self.activityQuietPeriod { return }
        lastProbe = activity
        if activity == .idle {
            clearSubagents()
        }
        if beforeSubagentWait != nil, case let .waiting(reason) = status {
            switch activity {
            case .idle: endSubagentWait()
            case .busy where reason != .elicitation: endSubagentWait()
            case .busy, .waiting: break
            }
            return
        }
        switch (activity, status) {
        case (.idle, .running), (.idle, .waiting):
            lastActivity = turnLastTool
            clearTurn()
            if let reset = turnExhaustedReset {
                turnExhaustedReset = nil
                limitInterruptedTurn = true
                status = .limit(resetsAt: reset)
            } else {
                status = .done
            }
        // T0: the probe stays `busy` while background tasks run after the main `Stop`; no turn is open.
        case (.busy, .done) where !backgroundRunning:
            turnExhaustedReset = nil
            turnStartedAt = now
            status = .running
        // An open dialog reports `waiting`, so `busy` means it was answered; "No" with a reason fires no hook.
        // Elicitation is kept: its probe status was never measured.
        case let (.busy, .waiting(reason)) where reason != .elicitation:
            pendingWaits.removeAll()
            status = .running
            lastActivity = turnLastTool
        case (.waiting, .done) where backgroundRunning:
            beforeSubagentWait = SavedStatus(status: status, activity: lastActivity)
            status = .waiting(.permission(tool: nil))
            lastActivity = .waiting(.permission(tool: nil), summary: nil)
        case (.waiting, .running), (.waiting, .done):
            status = .waiting(.permission(tool: nil))
            lastActivity = .waiting(.permission(tool: nil), summary: nil)
        default:
            break
        }
    }

    private static let questionTool = "AskUserQuestion"
    private static let elicitationKey = "elicitation"

    static func answer(from message: String) -> String? {
        ToolSummary.firstLine(of: message).map { String($0.prefix(maxAnswerCharacters)) }
    }

    private func conversationIndex(at stamp: Stamp) -> Int {
        conversations.lastIndex { conversation in
            conversation.startStamp.map { $0 < stamp } ?? true
        } ?? 0
    }

    private mutating func startConversation(stamp: Stamp, now: Date) {
        let index = conversationIndex(at: stamp) + 1
        conversations.insert(Conversation(startStamp: stamp, startedAt: now, answer: nil), at: index)
    }

    /// Older conversations are dropped: their `SessionEnd` came before this one.
    private mutating func endConversation(sessionID: String, stamp: Stamp, now: Date) {
        let index = conversationIndex(at: stamp)
        let ended = conversations[index]
        let next = conversations.indices.contains(index + 1) ? conversations[index + 1].startedAt : nil
        lastClearedConversation = ClearedConversation(
            sessionID: sessionID,
            startedAt: ended.startedAt,
            endedAt: next.map { min($0, now) } ?? now,
            lastAnswer: ended.answer
        )
        conversations.removeFirst(index)
    }

    private mutating func addWait(key: String, reason: WaitReason, summary: String?) {
        guard !pendingWaits.contains(where: { $0.key == key }) else { return }
        pendingWaits.append(PendingWait(key: key, reason: reason, summary: summary))
    }

    // A wait keyed by the tool name had no call id to bind to, so any end of that tool clears it.
    private mutating func finishCall(id: String?, tool: String) {
        if let id {
            openCalls.removeAll { $0.id == id }
            pendingWaits.removeAll { $0.key == id || $0.key == tool }
        } else {
            pendingWaits.removeAll { $0.key == tool }
        }
    }

    private mutating func settleAfterToolEvent() {
        if let oldest = pendingWaits.first {
            status = .waiting(oldest.reason)
            lastActivity = oldest.activity
        } else {
            status = .running
            lastActivity = turnLastTool
        }
    }

    private mutating func clearLimitInterruption() {
        limitInterruptedTurn = false
        turnExhaustedReset = nil
    }

    private mutating func clearTurn() {
        openCalls.removeAll()
        pendingWaits.removeAll()
        turnLastTool = nil
        beforeSubagentWait = nil
    }
}

/// The status a restored row without a launch shows.
public enum DormantStatus: Equatable, Sendable {
    case paused
    /// Only for a turn the limit cut short: Continue now and auto resume continue it.
    case limit(resetsAt: Date?)
    case ended
}

private extension SessionStatus {
    var isWaiting: Bool {
        if case .waiting = self { return true }
        return false
    }
}
