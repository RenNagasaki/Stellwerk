import AppKit
import Foundation
import Observation
import StellwerkCore
import SwiftTerm

/// What a session reports to the app model while it runs.
enum SessionEvent: Equatable {
    case statusChanged(SessionStatusChange)
    /// A next launch replaced `previous`; its messages are dropped from now on.
    case launched(sessionToken: String, launchToken: String, previous: String)
    /// Something a session record holds changed: a routed hook, the title, a launch, the git location or the
    /// changes baseline.
    case recordChanged(String)
    /// `PostToolUse` or `PostToolUseFailure` of the current launch.
    case toolFinished(token: String, tool: String)
    /// `Stop` of the current launch.
    case turnEnded(String)
    /// The folder was located in git and, for a repo, the baseline was taken or failed (at start and after a move).
    case changesPrepared(String)
    /// `/clear` ended a conversation that had a prompt; the archive keeps it as the history record `recordID`.
    case conversationCleared(token: String, recordID: String, ClearedConversation)
    /// An in-terminal `/resume` went back to a cleared conversation, so its history record goes.
    case clearRecordReentered(token: String, recordID: String)
}

/// One session (one row) with its launches one after another: each launch is one `claude` process with its own
/// launch token, settings file, terminal view and tracker. Only the current launch's messages count.
@MainActor
@Observable
final class SessionController {
    enum Bridge: Equatable {
        case available
        /// The detail names what is missing (server error or helper path).
        case unavailable(String)
    }

    enum LaunchProblem: Error, Equatable {
        case claudeNotFound
        case settingsNotWritten(String)
    }

    enum SignalsHint: Equatable {
        case blockedBySettings
        case bridgeUnavailable(String)
    }

    /// What the next launch of an ended session does: continue the Claude session, or start a new one.
    enum ResumeAction: Equatable {
        case resume
        case restart
    }

    typealias Sleep = ActivityProbeService.Sleep

    /// A pause whose turn ended without an idle probe result ends the process this long after the last hook.
    static let pauseFallback: Duration = .seconds(15)
    /// A session in a git folder starts its PTY at the latest this long after the launch, baseline or not.
    static let launchGateTimeout: Duration = .seconds(2)

    /// The session token: identity of the row, layouts, membership and user name; the first launch token.
    let token: String
    /// Changes only by a move into a worktree, from the next launch on.
    private(set) var folder: URL
    /// Fixed at launch: started as an independent session, not derived from the folder.
    let isIndependent: Bool
    /// The row's start; the header's "since" counts from it.
    let startedAt: Date
    /// The changes baseline of the session's working tree; kept across launches, replaced by a move.
    private(set) var baseline: ChangesBaseline?
    /// The snapshot at the start (or the move) failed, so "Since session start" is unavailable.
    private(set) var baselineFailed = false
    /// Where the folder lives in git; nil while it is located.
    private(set) var gitLocation: GitLocateResult?
    /// The folder the session moves to once the current turn is over.
    private(set) var pendingMoveFolder: URL?
    /// The folder the next launch runs in, set by a move until that launch starts.
    private(set) var nextLaunchFolder: URL?

    /// A move into this folder is pending or under way.
    var movingTo: URL? { pendingMoveFolder ?? nextLaunchFolder }

    /// The view is ready for the current launch, but the PTY waits for the launch gate.
    var waitsForLaunchGate: Bool {
        ptyReadyGeneration == launchGeneration && !launchGateOpen && !processStarted
    }
    private(set) var launchToken: String
    /// 0 for the first launch; hosts are keyed by it so every launch gets a fresh terminal host.
    private(set) var launchGeneration = 0
    private(set) var signalsHint: SignalsHint?
    private(set) var launchProblem: LaunchProblem?
    private(set) var router = SessionRouter()
    /// Claude Code's task title from the terminal title, kept across generic titles and launches.
    private(set) var claudeTitle: String?
    /// When the shown status line snapshot arrived; the account limits come from the newest one of any session.
    private(set) var snapshotReceivedAt: Date?
    private(set) var terminalView: SessionTerminalView?
    /// Closed or quit: no launch starts any more.
    private(set) var isClosed = false
    /// Claude session ids that got a prompt in an ended launch of this session.
    private(set) var promptedSessionIDs: Set<String> = []
    /// Claude session ids whose resume failed before Claude Code started the session.
    private(set) var unresumableSessionIDs: Set<String> = []
    /// Claude session id -> history record id, for conversations a `/clear` handed to the history.
    private(set) var archivedSessionIDs: [String: String] = [:]
    /// The saved record of a restored row that has not launched yet; its first launch clears it.
    private(set) var dormantRecord: SessionRecord?
    /// A restored row without a launch had a prompted conversation outside the history.
    private var dormantPrompted = false

    @ObservationIgnored private var launch: LaunchCommand?
    @ObservationIgnored private var resumedSessionID: String?
    @ObservationIgnored private var processStarted = false
    @ObservationIgnored private var relaunchPrompt: String?
    @ObservationIgnored private var pauseImmediately = false
    @ObservationIgnored private var idleAfterLastHook = false
    @ObservationIgnored private var pauseFallbackTask: Task<Void, Never>?
    /// The PTY waits for it: the baseline is ready, the folder is no git repo, or the gate timed out.
    @ObservationIgnored private var launchGateOpen = false
    @ObservationIgnored private var ptyReadyGeneration: Int?
    @ObservationIgnored private var preparation = 0
    @ObservationIgnored private var gateTimeoutTask: Task<Void, Never>?
    @ObservationIgnored private let changes: ChangesPreparing
    @ObservationIgnored private let gateSleep: Sleep
    @ObservationIgnored private let environment: [String: String]
    @ObservationIgnored private let files: SessionFiles
    @ObservationIgnored private let helperPath: String
    @ObservationIgnored private let bridge: @MainActor () -> Bridge
    @ObservationIgnored private let clock: @MainActor () -> Date
    @ObservationIgnored private let pauseSleep: Sleep
    @ObservationIgnored private let onEvent: @MainActor (SessionEvent) -> Void

    /// `bridge` is asked at every launch, so a later launch uses the bridge as it is then. With `initialResume`
    /// the first launch continues that Claude session (history, restore); its id counts as prompted. A restored
    /// row brings its saved state (`restored`) and a fresh `launchToken`; with `dormant` it does not launch until
    /// Resume, Restart or Continue now.
    init(
        token: String,
        folder: URL,
        isIndependent: Bool = false,
        environment: [String: String],
        files: SessionFiles,
        helperPath: String,
        bridge: @escaping @MainActor () -> Bridge,
        clock: @escaping @MainActor () -> Date,
        pauseSleep: @escaping Sleep = ActivityProbeService.taskSleep,
        changes: ChangesPreparing,
        gateSleep: @escaping Sleep = ActivityProbeService.taskSleep,
        initialResume: ResumeRequest? = nil,
        baseline: ChangesBaseline? = nil,
        launchToken: String? = nil,
        restored: OpenSession? = nil,
        dormant: DormantStatus? = nil,
        onEvent: @escaping @MainActor (SessionEvent) -> Void = { _ in }
    ) {
        self.token = token
        self.folder = folder
        self.isIndependent = isIndependent
        self.environment = environment
        self.files = files
        self.helperPath = helperPath
        self.bridge = bridge
        self.clock = clock
        self.pauseSleep = pauseSleep
        self.onEvent = onEvent
        self.changes = changes
        self.gateSleep = gateSleep
        self.baseline = baseline
        let firstLaunch = launchToken ?? token
        self.launchToken = firstLaunch
        startedAt = restored?.since ?? clock()
        claudeTitle = restored?.claudeTitle
        archivedSessionIDs = restored?.archivedSessionIDs ?? [:]
        signalsHint = currentSignalsHint()
        if let dormant, let restored {
            let resumeID = restored.isPrompted ? restored.record.resumeSessionID : nil
            router.register(token: firstLaunch, resumedSessionID: resumeID, now: restored.record.endedAt, dormant: dormant)
            dormantRecord = restored.record
            dormantPrompted = restored.isPrompted
            if let resumeID {
                promptedSessionIDs = [resumeID]
            }
        } else {
            router.register(token: firstLaunch, resumedSessionID: initialResume?.sessionID, now: startedAt)
            resumedSessionID = initialResume?.sessionID
            if let resumed = initialResume?.sessionID {
                promptedSessionIDs = [resumed]
            }
            switch prepareLaunch(token: firstLaunch, resume: initialResume) {
            case let .success(command):
                launch = command
                terminalView = makeTerminalView(generation: launchGeneration)
            case let .failure(problem):
                launchProblem = problem
            }
        }
        prepareChanges()
    }

    var tracker: SessionStatusTracker? { router[launchToken] }

    var folderName: String { folder.lastPathComponent }

    var status: SessionStatus { tracker?.status ?? .done }

    /// True from launch until SwiftTerm reports the exit; false when the launch failed.
    var processRunning: Bool {
        launch != nil && (tracker?.processRunning ?? false)
    }

    var pausePending: Bool { tracker?.pausePending ?? false }

    /// A restored row that has not launched yet: no process, no terminal view.
    var isDormant: Bool { tracker?.dormant != nil }

    /// The current process's pid once its PTY started.
    var processID: Int32? {
        guard processStarted, let pid = terminalView?.process?.shellPid, pid > 0 else { return nil }
        return pid
    }

    /// Without signals Stellwerk cannot tell an idle prompt from a fresh turn, so it cannot pause.
    var canPause: Bool {
        processRunning && signalsHint == nil && !isClosed && !pausePending && pendingMoveFolder == nil
    }

    /// The git toplevel of the folder, else the standardized folder; nil while the folder is located.
    var workingRoot: String? {
        guard let gitLocation else { return nil }
        return Self.location(of: gitLocation)?.toplevel ?? ProjectPath.standardize(folder.path)
    }

    /// The location of a repo folder, also of one whose `info/attributes` stops snapshots.
    var repoLocation: GitLocation? {
        gitLocation.flatMap(Self.location(of:))
    }

    private static func location(of result: GitLocateResult) -> GitLocation? {
        switch result {
        case let .repo(location), let .filtersInInfoAttributes(location): location
        case .notRepository, .refused, .gitUnavailable, .gitTooOld: nil
        }
    }

    /// Resume or Restart for an ended open session; nil while the process runs.
    var resumeAction: ResumeAction? {
        guard !processRunning, !isClosed else { return nil }
        return canResume ? .resume : .restart
    }

    /// The ended launch's Claude session id had a prompt and its resume never failed; without signals that
    /// cannot be known, so it counts as resumable.
    var canResume: Bool {
        if isDormant {
            return dormantPrompted && dormantRecord?.resumeSessionID != nil
        }
        guard launch != nil, let tracker else { return false }
        if signalsHint != nil { return true }
        let id = tracker.currentSessionID
        return allPromptedSessionIDs.contains(id) && !unresumableSessionIDs.contains(id)
    }

    /// What the shared activity probe needs; nil once the process has ended.
    var probeTarget: ActivityProbeService.Target? {
        guard let launch, processRunning else { return nil }
        return ActivityProbeService.Target(
            token: token,
            pid: processID,
            status: status,
            pausePending: pausePending,
            executable: launch.executable,
            environment: launch.environment
        )
    }

    // MARK: Messages

    /// A bridge message; only the current launch's messages count.
    func receive(_ message: RoutedMessage) {
        guard message.token == launchToken else { return }
        route(message)
    }

    /// A probe result matched by the current process's pid; it carries the session token.
    func receiveActivity(_ message: RoutedMessage) {
        guard case let .activity(activity) = message.input, processRunning else { return }
        // Read before the tracker's quiet period filter: a pause waits for this, not for the derived status.
        idleAfterLastHook = activity == .idle
        route(RoutedMessage(token: launchToken, input: message.input))
    }

    private func route(_ message: RoutedMessage) {
        let now = clock()
        let before = status
        let previousSnapshot = tracker?.latestSnapshot
        let clearedBefore = tracker?.lastClearedConversation
        router.route(message, now: now)
        switch message.input {
        case .statusLine:
            if tracker?.latestSnapshot != previousSnapshot {
                snapshotReceivedAt = now
            }
        case .hook:
            idleAfterLastHook = false
        case .activity:
            break
        }
        settlePause()
        emitChange(from: before, endedBy: nil)
        guard case let .hook(event, _) = message.input else { return }
        if Self.changesRecord(event.kind) {
            onEvent(.recordChanged(token))
        }
        switch event.kind {
        case let .postToolUse(tool), let .postToolUseFailure(tool, _, _):
            onEvent(.toolFinished(token: token, tool: tool))
        case .stop:
            onEvent(.turnEnded(token))
        case .sessionEnd(reason: "clear"):
            archiveClearedConversation(after: clearedBefore)
            claudeTitle = nil
            onEvent(.recordChanged(token))
        case .sessionStart(source: "resume"):
            guard let recordID = archivedSessionIDs.removeValue(forKey: event.sessionID) else { break }
            onEvent(.clearRecordReentered(token: token, recordID: recordID))
        default:
            break
        }
    }

    /// Hands a prompted conversation that `/clear` just ended to the history, under the title it still has.
    private func archiveClearedConversation(after clearedBefore: ClearedConversation?) {
        guard let cleared = tracker?.lastClearedConversation, cleared != clearedBefore,
              allPromptedSessionIDs.contains(cleared.sessionID), archivedSessionIDs[cleared.sessionID] == nil
        else { return }
        let recordID = UUID().uuidString.lowercased()
        archivedSessionIDs[cleared.sessionID] = recordID
        onEvent(.conversationCleared(token: token, recordID: recordID, cleared))
    }

    /// Prompted in any launch of this session, resumed ids included.
    private var allPromptedSessionIDs: Set<String> {
        promptedSessionIDs.union(tracker?.promptedSessionIDs ?? [])
    }

    /// Hooks that can change the session record: ids, prompts, tools and answers.
    private static func changesRecord(_ kind: HookEvent.Kind) -> Bool {
        switch kind {
        case .sessionStart, .userPromptSubmit, .preToolUse, .postToolUse, .postToolUseFailure, .stop, .stopFailure:
            true
        case .permissionRequest, .permissionDenied, .preCompact, .postCompact, .elicitation, .notification, .sessionEnd,
             .subagentStart, .subagentStop, .other:
            false
        }
    }

    // MARK: Stop, pause, relaunch

    /// SIGTERM after marking the stop as requested, so the exit shows as done, not as an error.
    func stop() {
        guard processRunning else { return }
        cancelPauseFallback()
        router.requestStop(token: launchToken)
        terminalView?.terminate()
    }

    /// Ends the process (app quit or close) and removes the settings file; no launch starts afterwards.
    func shutdown() {
        isClosed = true
        cancelPauseFallback()
        gateTimeoutTask?.cancel()
        stop()
        files.removeSettings(token: launchToken)
    }

    /// Ends the process once the current turn is over; at once when it is idle already.
    func pause() {
        guard canPause else { return }
        router.requestPause(token: launchToken)
        guard let tracker, tracker.pausePending else { return }
        pauseImmediately = tracker.pauseDue && tracker.sawSessionStart
        settlePause()
    }

    func cancelPause() {
        router.cancelPause(token: launchToken)
        pauseImmediately = false
        cancelPauseFallback()
    }

    /// Ends the running process and starts the next launch from its exit, or starts it at once when no process
    /// runs (also when the PTY has not started yet). The prompt is passed only when the next launch resumes.
    /// With `folder` the next launch runs there and takes a new changes baseline.
    func relaunch(prompt: String? = nil, folder: URL? = nil) {
        guard !isClosed else { return }
        if let folder {
            nextLaunchFolder = folder
        }
        pendingMoveFolder = nil
        if processRunning, processStarted {
            relaunchPrompt = prompt
            pauseImmediately = false
            cancelPauseFallback()
            router.requestRelaunch(token: launchToken)
            terminalView?.terminate()
        } else {
            startNextLaunch(prompt: prompt)
        }
    }

    /// Terminates once the turn is over and the process is idle: the request came while it was idle already,
    /// or a raw idle probe result arrived after the last hook. A blocked `Stop` hook continues the turn without
    /// any hook while the probe still reports busy (M4 T0), so a `Stop` alone is not enough.
    private func settlePause() {
        guard pendingTermination != nil, processRunning, !isClosed, terminationDue else {
            cancelPauseFallback()
            return
        }
        if pauseImmediately || idleAfterLastHook {
            terminateForPause()
        } else {
            schedulePauseFallback()
        }
    }

    /// Moves the session into `folder` once the current turn is over, by the same rule as a pause; the exit
    /// starts the next launch there. Pause is disabled meanwhile.
    func relaunchAfterTurn(folder: URL) {
        guard !isClosed, processRunning, !pausePending else { return }
        pendingMoveFolder = folder
        settlePause()
    }

    /// The session stays in its folder.
    func cancelPendingMove() {
        pendingMoveFolder = nil
        cancelPauseFallback()
    }

    /// What ends the process once the turn is over.
    private enum Termination {
        case pause
        case move(URL)
    }

    private var pendingTermination: Termination? {
        guard let tracker else { return nil }
        if tracker.pausePending { return .pause }
        return pendingMoveFolder.map(Termination.move)
    }

    /// The turn is over while the process still runs; for a pause the tracker decides.
    private var terminationDue: Bool {
        guard let tracker, tracker.sawSessionStart, let termination = pendingTermination else { return false }
        switch termination {
        case .pause:
            return tracker.pauseDue
        case .move:
            guard tracker.processRunning else { return false }
            switch tracker.status {
            case .done, .limit, .error: return true
            case .running, .waiting, .paused, .ended: return false
            }
        }
    }

    private func terminateForPause() {
        cancelPauseFallback()
        pauseImmediately = false
        switch pendingTermination {
        case .pause?:
            router.pauseTerminationSent(token: launchToken)
            terminalView?.terminate()
        case let .move(folder)?:
            relaunch(folder: folder)
        case nil:
            break
        }
    }

    private func schedulePauseFallback() {
        guard pauseFallbackTask == nil else { return }
        let sleep = pauseSleep
        pauseFallbackTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let remaining = self?.pauseFallbackRemaining() else { return }
                if remaining <= .zero {
                    self?.pauseFallbackElapsed()
                    return
                }
                await sleep(remaining)
            }
        }
    }

    /// Time left until the fallback after the last hook; nil when the pause no longer waits for it.
    private func pauseFallbackRemaining() -> Duration? {
        guard let tracker, terminationDue, !isClosed else { return nil }
        let lastHook = tracker.lastHookAt ?? clock()
        let elapsed = clock().timeIntervalSince(lastHook)
        return Self.pauseFallback - .milliseconds(Int64((elapsed * 1000).rounded()))
    }

    private func pauseFallbackElapsed() {
        pauseFallbackTask = nil
        guard terminationDue, processRunning, !isClosed else { return }
        terminateForPause()
    }

    private func cancelPauseFallback() {
        pauseFallbackTask?.cancel()
        pauseFallbackTask = nil
    }

    // MARK: Launches

    private func currentSignalsHint() -> SignalsHint? {
        switch bridge() {
        case let .unavailable(detail):
            return .bridgeUnavailable(detail)
        case .available:
            let effective = EffectiveSettings.resolve(projectDir: folder.path, environment: environment)
            return effective.signalsBlocked ? .blockedBySettings : nil
        }
    }

    /// Writes the launch's settings file (when the bridge works) and builds its command; on failure nothing is
    /// left behind.
    private func prepareLaunch(token: String, resume: ResumeRequest?) -> Result<LaunchCommand, LaunchProblem> {
        do {
            var settingsPath: String?
            if bridge() == .available {
                let effective = EffectiveSettings.resolve(projectDir: folder.path, environment: environment)
                let settings = try SessionSettings.make(
                    helperPath: helperPath, socketPath: files.socketPath, token: token, userStatusLine: effective.statusLine
                )
                settingsPath = try files.writeSettings(settings, token: token)
            }
            return .success(try LaunchCommand.make(
                token: token, settingsPath: settingsPath, environment: environment, resume: resume
            ))
        } catch LaunchCommandError.claudeNotFound {
            files.removeSettings(token: token)
            return .failure(.claudeNotFound)
        } catch {
            files.removeSettings(token: token)
            return .failure(.settingsNotWritten(error.localizedDescription))
        }
    }

    /// A failed build keeps the ended launch, its tracker and status; the header shows the problem.
    private func startNextLaunch(prompt: String?) {
        guard !isClosed, let ended = tracker else { return }
        if let next = nextLaunchFolder {
            nextLaunchFolder = nil
            folder = next
            baseline = nil
            prepareChanges()
        }
        promptedSessionIDs.formUnion(ended.promptedSessionIDs)
        let resume = canResume ? ResumeRequest(sessionID: ended.currentSessionID, prompt: prompt) : nil
        let next = UUID().uuidString.lowercased()
        let hint = currentSignalsHint()
        let command: LaunchCommand
        switch prepareLaunch(token: next, resume: resume) {
        case let .success(built): command = built
        case let .failure(problem):
            launchProblem = problem
            return
        }
        let before = status
        let previous = launchToken
        router.remove(token: previous)
        files.removeSettings(token: previous)
        let now = clock()
        router.register(token: next, resumedSessionID: resume?.sessionID, now: now)
        launchToken = next
        launch = command
        dormantRecord = nil
        dormantPrompted = false
        resumedSessionID = resume?.sessionID
        signalsHint = hint
        launchProblem = nil
        processStarted = false
        relaunchPrompt = nil
        pauseImmediately = false
        idleAfterLastHook = false
        launchGeneration += 1
        terminalView = makeTerminalView(generation: launchGeneration)
        onEvent(.launched(sessionToken: token, launchToken: next, previous: previous))
        emitChange(from: before, endedBy: nil)
        onEvent(.recordChanged(token))
    }

    private func makeTerminalView(generation: Int) -> SessionTerminalView {
        SessionTerminalView(processDelegate: self) { [weak self] in
            self?.startProcess(generation: generation)
        }
    }

    /// The view is ready; the PTY starts once the launch gate is open as well.
    private func startProcess(generation: Int) {
        ptyReadyGeneration = generation
        startProcessIfGateOpen()
    }

    private func startProcessIfGateOpen() {
        guard launchGateOpen, let generation = ptyReadyGeneration, generation == launchGeneration, !isClosed,
              let launch, let terminalView, !processStarted
        else { return }
        processStarted = true
        terminalView.startProcess(
            executable: launch.executable,
            args: launch.arguments,
            environment: launch.environmentList,
            execName: nil,
            currentDirectory: folder.path
        )
        terminalView.window?.makeFirstResponder(terminalView)
    }

    private func processEnded(_ exit: ProcessExit) {
        let before = status
        router.processExited(token: launchToken, exit, now: clock())
        files.removeSettings(token: launchToken)
        cancelPauseFallback()
        pendingMoveFolder = nil
        guard let tracker else { return }
        if let resumed = resumedSessionID, signalsHint == nil, tracker.endedBy == .process, exit != .exited(0),
           !tracker.sawSessionStart {
            unresumableSessionIDs.insert(resumed)
        }
        emitChange(from: before, endedBy: tracker.endedBy)
        if tracker.endedBy == .relaunch, !isClosed {
            startNextLaunch(prompt: relaunchPrompt)
        }
    }

    func titleChanged(_ raw: String) {
        guard let title = TerminalTitle.parse(raw), title != claudeTitle else { return }
        claudeTitle = title
        onEvent(.recordChanged(token))
    }

    // MARK: Changes

    /// Locates the folder in git and, for a repo without a baseline, takes one. The launch gate opens when the
    /// baseline is ready, when the folder is no repo, or `launchGateTimeout` after the launch.
    private func prepareChanges() {
        preparation += 1
        let current = preparation
        launchGateOpen = false
        gitLocation = nil
        baselineFailed = false
        gateTimeoutTask?.cancel()
        let sleep = gateSleep
        gateTimeoutTask = Task { [weak self] in
            await sleep(Self.launchGateTimeout)
            guard !Task.isCancelled else { return }
            self?.openLaunchGate(current)
        }
        let folder = folder
        let environment = environment
        let changes = changes
        Task { [weak self] in
            let located = await changes.locate(folder: folder, environment: environment)
            guard let self, current == preparation, !isClosed else { return }
            gitLocation = located
            onEvent(.recordChanged(token))
            guard case let .repo(location) = located, baseline == nil else {
                openLaunchGate(current)
                onEvent(.changesPrepared(token))
                return
            }
            let taken = await changes.snapshot(location: location, environment: environment, takenAt: clock())
            guard current == preparation, !isClosed else { return }
            baseline = taken
            baselineFailed = taken == nil
            openLaunchGate(current)
            onEvent(.recordChanged(token))
            onEvent(.changesPrepared(token))
        }
    }

    private func openLaunchGate(_ forPreparation: Int) {
        guard forPreparation == preparation, !launchGateOpen else { return }
        launchGateOpen = true
        gateTimeoutTask?.cancel()
        gateTimeoutTask = nil
        startProcessIfGateOpen()
    }

    // MARK: Recording

    /// The session as the archive keeps it, a live one as if it ended now; nil when signals are available and no
    /// prompted conversation is left outside the history.
    func record(name: String, groupID: GroupID?, userName: String?, now: Date) -> SessionRecord? {
        guard let tracker else { return nil }
        if let saved = dormantRecord {
            guard dormantPrompted else { return nil }
            return makeRecord(
                id: token, resumeSessionID: canResume ? saved.resumeSessionID : nil, name: name, groupID: groupID,
                userName: userName, lastActivity: saved.lastActivity, outcome: saved.outcome,
                startedAt: saved.startedAt, endedAt: now
            )
        }
        guard isPrompted else { return nil }
        let outcome = recordedOutcome(tracker)
        return makeRecord(
            id: token,
            resumeSessionID: canResume ? tracker.currentSessionID : nil,
            name: name,
            groupID: groupID,
            userName: userName,
            lastActivity: recordedActivity(tracker, outcome: outcome),
            outcome: outcome,
            startedAt: tracker.conversationStartedAt,
            endedAt: now
        )
    }

    /// Without signals any conversation may have had a prompt, so it counts as prompted.
    private var isPrompted: Bool {
        signalsHint != nil || !allPromptedSessionIDs.subtracting(archivedSessionIDs.keys).isEmpty
    }

    /// The row as sessions.json keeps it for the next start; `endedAt` is the status's start, so an unchanged row
    /// gives the same value.
    func openSession(
        name: String, groupID: GroupID?, userName: String?, optedOut: Bool, limitResetsAt: Date?
    ) -> OpenSession? {
        guard let tracker else { return nil }
        if let saved = dormantRecord {
            let isLimit = if case .limit = tracker.dormant { true } else { false }
            let record = makeRecord(
                id: token, resumeSessionID: canResume ? saved.resumeSessionID : nil, name: name, groupID: groupID,
                userName: userName, lastActivity: saved.lastActivity,
                outcome: tracker.dormant == .paused ? .paused : saved.outcome,
                startedAt: saved.startedAt, endedAt: tracker.statusSince
            )
            // A dormant limit row saves as a running interrupted one: RestorePlan restores only those as limit rows.
            return OpenSession(
                token: token, record: record, wasRunning: isLimit, isPrompted: dormantPrompted,
                limitInterrupted: isLimit, limitResetsAt: isLimit ? limitResetsAt : nil, autoResumeOptedOut: optedOut,
                claudeTitle: claudeTitle, archivedSessionIDs: archivedSessionIDs, since: startedAt
            )
        }
        let outcome = recordedOutcome(tracker)
        let record = makeRecord(
            id: token,
            resumeSessionID: canResume ? tracker.currentSessionID : nil,
            name: name,
            groupID: groupID,
            userName: userName,
            lastActivity: recordedActivity(tracker, outcome: outcome),
            outcome: outcome,
            startedAt: tracker.conversationStartedAt,
            endedAt: tracker.statusSince
        )
        let limitInterrupted = if case .limit = tracker.status { tracker.limitInterruptedTurn } else { false }
        return OpenSession(
            token: token,
            record: record,
            lastPid: processID,
            wasRunning: processRunning,
            isPrompted: isPrompted,
            pausePending: pausePending,
            limitInterrupted: limitInterrupted,
            limitResetsAt: limitInterrupted ? limitResetsAt : nil,
            autoResumeOptedOut: optedOut,
            claudeTitle: claudeTitle,
            archivedSessionIDs: archivedSessionIDs,
            since: startedAt
        )
    }

    /// The history record of a conversation that `/clear` ended.
    func clearedRecord(
        _ cleared: ClearedConversation, id: String, name: String, groupID: GroupID?, userName: String?
    ) -> SessionRecord {
        makeRecord(
            id: id,
            resumeSessionID: cleared.sessionID,
            name: name,
            groupID: groupID,
            userName: userName,
            lastActivity: cleared.lastAnswer.map(RecordedActivity.answer),
            outcome: .done,
            startedAt: cleared.startedAt,
            endedAt: cleared.endedAt
        )
    }

    private func makeRecord(
        id: String,
        resumeSessionID: String?,
        name: String,
        groupID: GroupID?,
        userName: String?,
        lastActivity: RecordedActivity?,
        outcome: SessionOutcome,
        startedAt: Date,
        endedAt: Date
    ) -> SessionRecord {
        SessionRecord(
            id: id,
            resumeSessionID: resumeSessionID,
            folder: ProjectPath.standardize(folder.path),
            workingRoot: workingRoot ?? ProjectPath.standardize(folder.path),
            isIndependent: isIndependent,
            groupID: groupID,
            userName: userName,
            name: name,
            lastActivity: lastActivity,
            outcome: outcome,
            startedAt: startedAt,
            endedAt: endedAt,
            baseline: baseline
        )
    }

    /// "Stopped" only for a turn that was cut: a live session mid-turn, or a stop that ended one.
    private func recordedOutcome(_ tracker: SessionStatusTracker) -> SessionOutcome {
        switch tracker.status {
        case .running, .waiting: .stopped
        case .paused: .paused
        case .error: .error
        case .limit: .limit
        case .done: !processRunning && tracker.stoppedDuringTurn ? .stopped : .done
        case .ended: tracker.stoppedDuringTurn ? .stopped : .done
        }
    }

    private func recordedActivity(_ tracker: SessionStatusTracker, outcome: SessionOutcome) -> RecordedActivity? {
        switch outcome {
        case .done:
            return tracker.lastAnswer.map(RecordedActivity.answer)
        case .stopped, .limit:
            return RecordedActivity(tracker.lastTool)
        case .error:
            if case .failure = tracker.lastActivity {
                return RecordedActivity(tracker.lastActivity)
            }
            if case let .error(failure) = tracker.status {
                return .failure(RecordedFailure(failure), text: nil)
            }
            return nil
        case .paused:
            return nil
        }
    }

    private func emitChange(from before: SessionStatus, endedBy: EndCause?) {
        let after = status
        guard after != before else { return }
        onEvent(.statusChanged(SessionStatusChange(
            token: token,
            from: before,
            to: after,
            processRunning: processRunning,
            endedBy: endedBy,
            turnStartedAt: tracker?.turnStartedAt,
            at: clock(),
            endsSubagentWait: tracker?.endedSubagentWait ?? false
        )))
    }
}

/// Callbacks of an earlier launch's view never reach the current launch.
extension SessionController: LocalProcessTerminalViewDelegate {
    func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}

    func setTerminalTitle(source: LocalProcessTerminalView, title: String) {
        guard source === terminalView else { return }
        titleChanged(title)
    }

    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}

    func processTerminated(source: TerminalView, exitCode: Int32?) {
        guard source === terminalView else { return }
        processEnded(ProcessExit(swiftTermExitCode: exitCode))
    }

    /// SwiftTerm reports a failed exec as exit code 127; a failure before the fork is mapped the same way.
    func processFailedToStart(source: TerminalView, error: LocalProcessError) {
        guard source === terminalView else { return }
        processEnded(.exited(127))
    }
}
