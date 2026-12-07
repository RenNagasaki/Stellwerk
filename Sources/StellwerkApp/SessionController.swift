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

    /// The session token: identity of the row, layouts, membership and user name; the first launch token.
    let token: String
    let folder: URL
    /// Fixed at launch: started as an independent session, not derived from the folder.
    let isIndependent: Bool
    let startedAt: Date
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

    @ObservationIgnored private var launch: LaunchCommand?
    @ObservationIgnored private var resumedSessionID: String?
    @ObservationIgnored private var processStarted = false
    @ObservationIgnored private var relaunchPrompt: String?
    @ObservationIgnored private var pauseImmediately = false
    @ObservationIgnored private var idleAfterLastHook = false
    @ObservationIgnored private var pauseFallbackTask: Task<Void, Never>?
    @ObservationIgnored private let environment: [String: String]
    @ObservationIgnored private let files: SessionFiles
    @ObservationIgnored private let helperPath: String
    @ObservationIgnored private let bridge: @MainActor () -> Bridge
    @ObservationIgnored private let clock: @MainActor () -> Date
    @ObservationIgnored private let pauseSleep: Sleep
    @ObservationIgnored private let onEvent: @MainActor (SessionEvent) -> Void

    /// `bridge` is asked at every launch, so a later launch uses the bridge as it is then.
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
        launchToken = token
        startedAt = clock()
        router.register(token: token, now: startedAt)
        let hint = currentSignalsHint()
        signalsHint = hint
        switch prepareLaunch(token: token, resume: nil) {
        case let .success(command):
            launch = command
            terminalView = makeTerminalView(generation: launchGeneration)
        case let .failure(problem):
            launchProblem = problem
        }
    }

    var tracker: SessionStatusTracker? { router[launchToken] }

    var folderName: String { folder.lastPathComponent }

    var status: SessionStatus { tracker?.status ?? .done }

    /// True from launch until SwiftTerm reports the exit; false when the launch failed.
    var processRunning: Bool {
        launch != nil && (tracker?.processRunning ?? false)
    }

    var pausePending: Bool { tracker?.pausePending ?? false }

    /// Without signals Stellwerk cannot tell an idle prompt from a fresh turn, so it cannot pause.
    var canPause: Bool {
        processRunning && signalsHint == nil && !isClosed && !pausePending
    }

    /// Resume or Restart for an ended open session; nil while the process runs.
    var resumeAction: ResumeAction? {
        guard !processRunning, !isClosed else { return nil }
        return canResume ? .resume : .restart
    }

    /// The ended launch's Claude session id had a prompt and its resume never failed; without signals that
    /// cannot be known, so it counts as resumable.
    var canResume: Bool {
        guard launch != nil, let tracker else { return false }
        if signalsHint != nil { return true }
        let id = tracker.currentSessionID
        return promptedSessionIDs.union(tracker.promptedSessionIDs).contains(id) && !unresumableSessionIDs.contains(id)
    }

    /// What the shared activity probe needs; nil once the process has ended.
    var probeTarget: ActivityProbeService.Target? {
        guard let launch, processRunning else { return nil }
        let pid = processStarted ? terminalView?.process?.shellPid : nil
        return ActivityProbeService.Target(
            token: token,
            pid: pid.flatMap { $0 > 0 ? $0 : nil },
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
    func relaunch(prompt: String? = nil) {
        guard !isClosed else { return }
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
        guard let tracker, tracker.pausePending, processRunning, !isClosed else {
            cancelPauseFallback()
            return
        }
        guard tracker.pauseDue, tracker.sawSessionStart else {
            cancelPauseFallback()
            return
        }
        if pauseImmediately || idleAfterLastHook {
            terminateForPause()
        } else {
            schedulePauseFallback()
        }
    }

    private func terminateForPause() {
        cancelPauseFallback()
        pauseImmediately = false
        router.pauseTerminationSent(token: launchToken)
        terminalView?.terminate()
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
        guard let tracker, tracker.pauseDue, tracker.sawSessionStart, !isClosed else { return nil }
        let lastHook = tracker.lastHookAt ?? clock()
        let elapsed = clock().timeIntervalSince(lastHook)
        return Self.pauseFallback - .milliseconds(Int64((elapsed * 1000).rounded()))
    }

    private func pauseFallbackElapsed() {
        pauseFallbackTask = nil
        guard let tracker, tracker.pauseDue, processRunning, !isClosed else { return }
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
        router.register(token: next, resumedSessionID: resume?.sessionID, now: clock())
        launchToken = next
        launch = command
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
    }

    private func makeTerminalView(generation: Int) -> SessionTerminalView {
        SessionTerminalView(processDelegate: self) { [weak self] in
            self?.startProcess(generation: generation)
        }
    }

    private func startProcess(generation: Int) {
        guard generation == launchGeneration, !isClosed, let launch, let terminalView, !processStarted else { return }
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
            at: clock()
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
