import AppKit
import Foundation
import Observation
import StellwerkCore
import SwiftTerm

/// One launched `claude` process: its settings file, terminal, Claude Code's title and its own status tracker.
/// The one-token router per session keeps a hook of one session from invalidating views of another.
@MainActor
@Observable
final class SessionController {
    enum Bridge: Equatable {
        case available
        /// The detail names what is missing (server error or helper path).
        case unavailable(String)
    }

    enum LaunchProblem: Equatable {
        case claudeNotFound
        case settingsNotWritten(String)
    }

    enum SignalsHint: Equatable {
        case blockedBySettings
        case bridgeUnavailable(String)
    }

    let token: String
    let folder: URL
    /// Fixed at launch: started as an independent session, not derived from the folder.
    let isIndependent: Bool
    let startedAt: Date
    let signalsHint: SignalsHint?
    let launchProblem: LaunchProblem?
    private(set) var router: SessionRouter
    /// Claude Code's task title from the terminal title, kept across generic titles such as after `/clear`.
    private(set) var claudeTitle: String?
    /// When the shown status line snapshot arrived; the account limits come from the newest one of any session.
    private(set) var snapshotReceivedAt: Date?

    @ObservationIgnored private(set) var terminalView: SessionTerminalView?
    @ObservationIgnored private let launch: LaunchCommand?
    @ObservationIgnored private let files: SessionFiles
    @ObservationIgnored private let clock: @MainActor () -> Date
    @ObservationIgnored private var processStarted = false

    init(
        token: String,
        folder: URL,
        isIndependent: Bool = false,
        environment: [String: String],
        files: SessionFiles,
        helperPath: String,
        bridge: Bridge,
        clock: @escaping @MainActor () -> Date
    ) {
        self.token = token
        self.folder = folder
        self.isIndependent = isIndependent
        self.files = files
        self.clock = clock
        let now = clock()
        startedAt = now
        var router = SessionRouter()
        router.register(token: token, now: now)
        self.router = router

        let effective = EffectiveSettings.resolve(projectDir: folder.path, environment: environment)
        switch bridge {
        case let .unavailable(detail): signalsHint = .bridgeUnavailable(detail)
        case .available: signalsHint = effective.signalsBlocked ? .blockedBySettings : nil
        }

        var launch: LaunchCommand?
        var problem: LaunchProblem?
        do {
            var settingsPath: String?
            if bridge == .available {
                let settings = try SessionSettings.make(
                    helperPath: helperPath, socketPath: files.socketPath, token: token, userStatusLine: effective.statusLine
                )
                settingsPath = try files.writeSettings(settings, token: token)
            }
            launch = try LaunchCommand.make(token: token, settingsPath: settingsPath, environment: environment)
        } catch LaunchCommandError.claudeNotFound {
            problem = .claudeNotFound
        } catch {
            problem = .settingsNotWritten(error.localizedDescription)
        }
        self.launch = launch
        launchProblem = problem

        if launch == nil {
            files.removeSettings(token: token)
        } else {
            terminalView = SessionTerminalView(processDelegate: self) { [weak self] in
                self?.startProcess()
            }
        }
    }

    var tracker: SessionStatusTracker? { router[token] }

    var folderName: String { folder.lastPathComponent }

    var status: SessionStatus { tracker?.status ?? .done }

    /// True from launch until SwiftTerm reports the exit; false when the launch failed.
    var processRunning: Bool {
        launch != nil && (tracker?.processRunning ?? false)
    }

    /// What the shared activity probe needs; nil once the process has ended.
    var probeTarget: ActivityProbeService.Target? {
        guard let launch, processRunning else { return nil }
        let pid = processStarted ? terminalView?.process?.shellPid : nil
        return ActivityProbeService.Target(
            token: token,
            pid: pid.flatMap { $0 > 0 ? $0 : nil },
            status: status,
            executable: launch.executable,
            environment: launch.environment
        )
    }

    func receive(_ message: RoutedMessage) {
        let now = clock()
        let previous = tracker?.latestSnapshot
        router.route(message, now: now)
        if case .statusLine = message.input, tracker?.latestSnapshot != previous {
            snapshotReceivedAt = now
        }
    }

    /// SIGTERM after marking the stop as requested, so the exit shows as done, not as an error.
    func stop() {
        guard processRunning else { return }
        router.requestStop(token: token)
        terminalView?.terminate()
    }

    /// Ends the process (app quit or close) and removes the settings file.
    func shutdown() {
        stop()
        files.removeSettings(token: token)
    }

    private func startProcess() {
        guard let launch, let terminalView, !processStarted else { return }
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
        router.processExited(token: token, exit, now: clock())
        files.removeSettings(token: token)
    }

    private func titleChanged(_ raw: String) {
        guard let title = TerminalTitle.parse(raw), title != claudeTitle else { return }
        claudeTitle = title
    }
}

extension SessionController: LocalProcessTerminalViewDelegate {
    func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}

    func setTerminalTitle(source: LocalProcessTerminalView, title: String) {
        titleChanged(title)
    }

    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}

    func processTerminated(source: TerminalView, exitCode: Int32?) {
        processEnded(ProcessExit(swiftTermExitCode: exitCode))
    }

    /// SwiftTerm reports a failed exec as exit code 127; a failure before the fork is mapped the same way.
    func processFailedToStart(source: TerminalView, error: LocalProcessError) {
        processEnded(.exited(127))
    }
}
