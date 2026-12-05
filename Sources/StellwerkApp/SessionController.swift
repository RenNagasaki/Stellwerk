import AppKit
import Foundation
import Observation
import StellwerkCore
import SwiftTerm

/// One launched `claude` process: its settings file, terminal, status tracker and activity probe.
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
    let signalsHint: SignalsHint?
    let launchProblem: LaunchProblem?
    private(set) var router: SessionRouter

    @ObservationIgnored private(set) var terminalView: SessionTerminalView?
    @ObservationIgnored private let launch: LaunchCommand?
    @ObservationIgnored private let files: SessionFiles
    @ObservationIgnored private var probeTask: Task<Void, Never>?
    @ObservationIgnored private var processStarted = false

    init(
        token: String,
        folder: URL,
        environment: [String: String],
        files: SessionFiles,
        helperPath: String,
        bridge: Bridge
    ) {
        self.token = token
        self.folder = folder
        self.files = files
        var router = SessionRouter()
        router.register(token: token)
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

    /// True from launch until SwiftTerm reports the exit; false when the launch failed.
    var processRunning: Bool {
        launch != nil && (tracker?.processRunning ?? false)
    }

    func receive(_ message: RoutedMessage) {
        router.route(message, now: Date())
    }

    /// Ends the process (app quit) or releases a finished session.
    func shutdown() {
        probeTask?.cancel()
        probeTask = nil
        if processRunning {
            terminalView?.terminate()
        }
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
        startActivityProbe(launch: launch)
    }

    private func processEnded(_ exit: ProcessExit) {
        probeTask?.cancel()
        probeTask = nil
        router.processExited(token: token, exit)
        files.removeSettings(token: token)
    }

    /// Probes run one at a time; the interval follows the status the probe could still change.
    private func startActivityProbe(launch: LaunchCommand) {
        probeTask = Task { [weak self, token] in
            while !Task.isCancelled {
                let interval = self?.probeInterval ?? .seconds(5)
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled, let self, self.processRunning else { return }
                guard self.probeInterval != nil, let pid = self.terminalView?.process?.shellPid, pid > 0 else {
                    continue
                }
                let activity = await AgentActivity.probeAsync(
                    pid: pid, claudePath: launch.executable, environment: launch.environment
                )
                guard !Task.isCancelled, let activity, self.processRunning else { continue }
                self.receive(RoutedMessage(token: token, input: .activity(activity)))
            }
        }
    }

    private var probeInterval: Duration? {
        guard processRunning, let status = tracker?.status else { return nil }
        switch status {
        case .running, .waiting: return .seconds(2)
        case .done: return .seconds(5)
        case .paused, .error, .limit: return nil
        }
    }
}

extension SessionController: LocalProcessTerminalViewDelegate {
    func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}

    func setTerminalTitle(source: LocalProcessTerminalView, title: String) {}

    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}

    func processTerminated(source: TerminalView, exitCode: Int32?) {
        processEnded(ProcessExit(swiftTermExitCode: exitCode))
    }

    /// SwiftTerm reports a failed exec as exit code 127; a failure before the fork is mapped the same way.
    func processFailedToStart(source: TerminalView, error: LocalProcessError) {
        processEnded(.exited(127))
    }
}
