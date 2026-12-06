import Foundation

/// Derives the status of one launched `claude` process from its hooks, status line snapshots, activity probes
/// and process exit. Rules and their evidence: docs/m0-spike.md and the M1 plan's "Status tracker".
public struct SessionStatusTracker: Equatable, Sendable {
    /// Activity probes lag behind hooks; a probe this close to the last hook may describe an older state.
    public static let activityQuietPeriod: TimeInterval = 3
    public static let maxAnswerCharacters = 200

    public private(set) var status: SessionStatus = .done {
        didSet { if status != oldValue { statusSince = eventTime } }
    }
    public private(set) var statusSince: Date
    public private(set) var lastActivity: SessionActivity?
    public private(set) var processRunning = true
    public private(set) var currentSessionID: String
    public private(set) var endReason: String?
    public private(set) var lastStamp: Stamp?
    public private(set) var lastHookAt: Date?
    public private(set) var latestSnapshot: StatusLineSnapshot?

    private var latestSnapshotStamp: Stamp?
    private var eventTime: Date
    private var pauseRequested = false
    private var stopRequested = false
    private var openCalls: [OpenCall] = []
    private var pendingWaits: [PendingWait] = []
    private var turnLastTool: SessionActivity?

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

    public init(launchToken: String, now: Date = Date()) {
        currentSessionID = launchToken
        statusSince = now
        eventTime = now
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
        pauseRequested = true
    }

    /// The next process exit, with any code or signal, is the end the user asked for.
    public mutating func requestStop() {
        stopRequested = true
    }

    public mutating func processExited(_ exit: ProcessExit, now: Date = Date()) {
        guard processRunning else { return }
        eventTime = now
        processRunning = false
        clearTurn()
        if stopRequested {
            status = .done
            lastActivity = nil
            return
        }
        if pauseRequested {
            status = .paused
            return
        }
        switch exit {
        case .exited(0):
            status = .done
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
        if case let .sessionEnd(reason) = event.kind {
            endReason = reason
        }
        guard processRunning else { return }
        if let lastStamp, stamp < lastStamp { return }
        lastStamp = stamp

        switch event.kind {
        case .sessionStart:
            currentSessionID = event.sessionID
        case .userPromptSubmit:
            clearTurn()
            status = .running
            lastActivity = nil
        case let .preToolUse(tool, summary):
            if let id = event.toolUseID {
                openCalls.append(OpenCall(id: id, tool: tool))
            }
            if tool == Self.questionTool {
                addWait(key: event.toolUseID ?? tool, reason: .question, summary: summary)
            } else {
                turnLastTool = .tool(name: tool, summary: summary)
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
            clearTurn()
            status = .done
            lastActivity = message.flatMap(Self.answer(from:)).map(SessionActivity.answer)
        case let .stopFailure(reason, details, message):
            clearTurn()
            if reason == .rateLimit {
                status = .limit(resetsAt: nil)
                lastActivity = nil
            } else {
                let failure = SessionFailure.stopFailure(reason, details: details)
                status = .error(failure)
                lastActivity = .failure(failure, text: details ?? message)
            }
        // PermissionDenied and Elicitation are not subscribed; the activity probe covers them.
        case .sessionEnd, .other, .permissionDenied, .elicitation:
            break
        }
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
        case .running, .waiting, .paused: break
        }
    }

    private mutating func applyActivity(_ activity: AgentStatus, now: Date) {
        guard processRunning else { return }
        if let lastHookAt, now.timeIntervalSince(lastHookAt) < Self.activityQuietPeriod { return }
        switch (activity, status) {
        case (.idle, .running), (.idle, .waiting):
            lastActivity = turnLastTool
            clearTurn()
            status = .done
        case (.busy, .done):
            status = .running
        case (.waiting, .running), (.waiting, .done):
            status = .waiting(.permission(tool: nil))
            lastActivity = .waiting(.permission(tool: nil), summary: nil)
        default:
            break
        }
    }

    private static let questionTool = "AskUserQuestion"

    static func answer(from message: String) -> String? {
        ToolSummary.firstLine(of: message).map { String($0.prefix(maxAnswerCharacters)) }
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

    private mutating func clearTurn() {
        openCalls.removeAll()
        pendingWaits.removeAll()
        turnLastTool = nil
    }
}
