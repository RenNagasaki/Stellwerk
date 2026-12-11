import Darwin
import Foundation
@testable import Stellwerk
import StellwerkCore
import SwiftTerm
import Synchronization
import Testing

private final class BundleMarker {}

/// Counts calls and fails each one; harnesses without the stub have no live session to probe.
final class RecordingRunner: CommandRunning {
    private let count = Mutex(0)

    var calls: Int { count.withLock { $0 } }

    func run(executable: String, arguments: [String], environment: [String: String], timeout: Duration) -> CommandResult? {
        count.withLock { $0 += 1 }
        return nil
    }
}

/// Answers `git --version` with a supported version and every other git call with "not a repository", so no
/// test runs the real git unless it opts in and every session folder counts as outside git.
final class NotARepositoryGitRunner: ErrorReportingCommandRunning {
    private let count = Mutex(0)

    var calls: Int { count.withLock { $0 } }

    func run(executable: String, arguments: [String], environment: [String: String], timeout: Duration) -> CommandResult? {
        runCapturingStderr(
            executable: executable, arguments: arguments, environment: environment, timeout: timeout,
            maxStdout: CapturedResult.defaultMaxStdout, maxStderr: CapturedResult.defaultMaxStderr
        )?.result
    }

    func runCapturingStderr(
        executable: String,
        arguments: [String],
        environment: [String: String],
        timeout: Duration,
        maxStdout: Int,
        maxStderr: Int
    ) -> CapturedResult? {
        count.withLock { $0 += 1 }
        if arguments == ["--version"] {
            return CapturedResult(
                result: CommandResult(exitStatus: 0, stdout: Data("git version 2.54.0\n".utf8)),
                stderr: Data(), stdoutTruncated: false
            )
        }
        return CapturedResult(
            result: CommandResult(exitStatus: 128, stdout: Data()),
            stderr: Data("fatal: not a git repository (or any of the parent directories): .git\n".utf8),
            stdoutTruncated: false
        )
    }
}

/// Holds the login environment back until `open()`; open from the start unless a test closes it.
final class EnvironmentGate: Sendable {
    private struct State {
        var isOpen: Bool
        var waiters: [CheckedContinuation<Void, Never>] = []
    }

    private let state: Mutex<State>

    init(open: Bool = true) {
        state = Mutex(State(isOpen: open))
    }

    func wait() async {
        await withCheckedContinuation { continuation in
            let resumeNow = state.withLock { state -> Bool in
                if state.isOpen { return true }
                state.waiters.append(continuation)
                return false
            }
            if resumeNow { continuation.resume() }
        }
    }

    func open() {
        let waiters = state.withLock { state -> [CheckedContinuation<Void, Never>] in
            state.isOpen = true
            defer { state.waiters = [] }
            return state.waiters
        }
        for waiter in waiters { waiter.resume() }
    }
}

/// One `AppModel` with its own temp folder, socket, stores, clock and sleeps. Only with `live` is a `claude` (the
/// stub) on the PATH. The archive is transient unless given; snapshots stay below the temp folder.
@MainActor
final class AppHarness {
    /// The real helper SwiftPM builds next to the test bundle.
    static var helperPath: String {
        Bundle(for: BundleMarker.self).bundleURL
            .deletingLastPathComponent()
            .appendingPathComponent("stellwerk-bridge")
            .path
    }

    let root: URL
    let store: WorkspaceStore
    let picker = QueuedFolderPicker()
    let scanner = ControlledScanner()
    let lister: FolderListing
    /// Europe/Berlin, so a time just before midnight UTC is already the next day in folder names.
    let timeZone = TimeZone(identifier: "Europe/Berlin")!
    /// The injected home folder; the independent root defaults to `home/claude-sessions`.
    let home: URL
    let clock = TestClock()
    let sleeper = ManualSleeper()
    /// Drives the attention center's 30 s limit tick.
    let attentionSleeper = ManualSleeper()
    /// Drives the 15 s pause fallback of every session.
    let pauseSleeper = ManualSleeper()
    let notifier = FakeNotifier()
    let badge = FakeDockBadge()
    let activity: FakeAppActivity
    let urlOpener = FakeURLOpener()
    /// Shared by the fake design presenter and remover.
    let designLog: DesignEventLog
    let designPresenter: FakeDesignPresenter
    let designRemover: FakeDesignRemover
    /// The presenter and activity the model uses: the fakes unless a test passes real ones.
    let presenter: DesignWindowPresenting
    let appActivity: AppActivity
    let environment: [String: String]
    let agentsFile: URL
    let files: SessionFiles
    let probeRunner: CommandRunning
    /// Drives the session archive's save delay.
    let archiveSleeper = ManualSleeper()
    let snapshotsRoot: URL
    let gitRunner: ErrorReportingCommandRunning
    /// Drives the 3 s debounce of the changes totals.
    let changesSleeper = ManualSleeper()
    /// Drives the 2 s launch gate of sessions in git folders; never fired unless a test does.
    let gateSleeper = ManualSleeper()
    /// Drives the 5 s usage tick.
    let usageSleeper = ManualSleeper()
    /// Drives the model's minute tick of the sidebar history period.
    let minuteSleeper = ManualSleeper()
    /// Drives the 2 s re-check of a restored row whose id runs in the previous run's still exiting process.
    let restoreSleeper = ManualSleeper()
    let pulseSleeper = ManualSleeper()
    let environmentGate: EnvironmentGate
    /// The archive store the next `makeModel()` uses.
    var archiveStore: SessionArchiveStore
    private(set) var model: AppModel
    private var lastStamp: UInt64 = 0

    init(
        live: Bool = false,
        store: WorkspaceStore = MemoryWorkspaceStore(),
        lister: FolderListing = FolderLister(),
        archiveStore: SessionArchiveStore = TransientSessionArchiveStore(),
        environmentGate: EnvironmentGate = EnvironmentGate(),
        gitRunner: ErrorReportingCommandRunning = NotARepositoryGitRunner(),
        designPresenter: DesignWindowPresenting? = nil,
        appActivity: AppActivity? = nil
    ) throws {
        let log = DesignEventLog()
        let fakePresenter = FakeDesignPresenter(log: log)
        let fakeActivity = FakeAppActivity()
        designLog = log
        self.designPresenter = fakePresenter
        designRemover = FakeDesignRemover(log: log)
        presenter = designPresenter ?? fakePresenter
        activity = fakeActivity
        self.appActivity = appActivity ?? fakeActivity
        // Short folder name: the socket path must stay below the 104 byte limit.
        let name = "stw-" + String(UUID().uuidString.prefix(8))
        root = FileManager.default.temporaryDirectory.appendingPathComponent(name, isDirectory: true)
        let fileManager = FileManager.default
        let stubDirectory = root.appendingPathComponent("bin", isDirectory: true)
        let configDirectory = root.appendingPathComponent("config", isDirectory: true)
        home = root.appendingPathComponent("home", isDirectory: true)
        for directory in [stubDirectory, configDirectory, root.appendingPathComponent("projects"), home] {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        agentsFile = root.appendingPathComponent("agents.json")
        try Data("[]".utf8).write(to: agentsFile)
        if live {
            _ = try StubClaude.write(to: stubDirectory)
        }
        environment = [
            "PATH": "\(stubDirectory.path):/usr/bin:/bin",
            "HOME": root.path,
            "CLAUDE_CONFIG_DIR": configDirectory.path,
            "STELLWERK_MANAGED_SETTINGS": root.appendingPathComponent("no-managed-settings.json").path,
            StubClaude.agentsVariable: agentsFile.path,
        ]
        self.store = store
        self.lister = lister
        self.archiveStore = archiveStore
        self.environmentGate = environmentGate
        self.gitRunner = gitRunner
        snapshotsRoot = root.appendingPathComponent("snapshots", isDirectory: true)
        files = SessionFiles(directory: root.appendingPathComponent("s").path)
        probeRunner = live ? SpawnCommandRunner() : RecordingRunner()
        model = Self.makeModel(
            files: files, picker: picker, scanner: scanner, lister: lister, home: home, timeZone: timeZone, store: store,
            runner: probeRunner, clock: clock, environment: environment,
            sleepers: (sleeper, attentionSleeper, pauseSleeper, changesSleeper, gateSleeper),
            attention: (notifier, badge, self.appActivity, urlOpener),
            archive: (archiveStore, archiveSleeper, snapshotsRoot, gitRunner),
            design: (presenter, designRemover),
            environmentGate: environmentGate,
            usageSleeper: usageSleeper,
            minuteSleeper: minuteSleeper,
            restoreSleeper: restoreSleeper,
            pulseSleeper: pulseSleeper
        )
    }

    /// A new model on the same stores and folders, as after an app restart.
    func makeModel() -> AppModel {
        Self.makeModel(
            files: files, picker: picker, scanner: scanner, lister: lister, home: home, timeZone: timeZone, store: store,
            runner: probeRunner, clock: clock, environment: environment,
            sleepers: (sleeper, attentionSleeper, pauseSleeper, changesSleeper, gateSleeper),
            attention: (notifier, badge, self.appActivity, urlOpener),
            archive: (archiveStore, archiveSleeper, snapshotsRoot, gitRunner),
            design: (presenter, designRemover),
            environmentGate: environmentGate,
            usageSleeper: usageSleeper,
            minuteSleeper: minuteSleeper,
            restoreSleeper: restoreSleeper,
            pulseSleeper: pulseSleeper
        )
    }

    /// Replaces the model without shutting the old one down (a crash); the caller has frozen the old archive.
    func replaceModel() -> AppModel {
        model = makeModel()
        return model
    }

    private static func makeModel(
        files: SessionFiles,
        picker: QueuedFolderPicker,
        scanner: ControlledScanner,
        lister: FolderListing,
        home: URL,
        timeZone: TimeZone,
        store: WorkspaceStore,
        runner: CommandRunning,
        clock: TestClock,
        environment: [String: String],
        sleepers: (probe: ManualSleeper, attention: ManualSleeper, pause: ManualSleeper, changes: ManualSleeper,
                   gate: ManualSleeper),
        attention: (notifier: FakeNotifier, badge: FakeDockBadge, activity: AppActivity, opener: FakeURLOpener),
        archive: (store: SessionArchiveStore, sleeper: ManualSleeper, snapshotsRoot: URL, git: ErrorReportingCommandRunning),
        design: (presenter: DesignWindowPresenting, remover: DesignWebDataRemoving),
        environmentGate: EnvironmentGate,
        usageSleeper: ManualSleeper,
        minuteSleeper: ManualSleeper,
        restoreSleeper: ManualSleeper,
        pulseSleeper: ManualSleeper
    ) -> AppModel {
        AppModel(
            files: files,
            helperPath: helperPath,
            folderPicker: picker,
            workspaceStore: store,
            probeRunner: runner,
            clock: { clock.now },
            homeDirectory: home,
            folderScanner: scanner,
            folderLister: lister,
            timeZone: timeZone,
            archiveStore: archive.store,
            snapshotsRoot: archive.snapshotsRoot,
            gitRunner: archive.git,
            designPresenter: design.presenter,
            designDataRemover: design.remover,
            loadEnvironment: {
                await environmentGate.wait()
                return environment
            },
            probeSleep: sleepers.probe.sleep,
            attentionSleep: sleepers.attention.sleep,
            pauseSleep: sleepers.pause.sleep,
            archiveSleep: archive.sleeper.sleep,
            changesSleep: sleepers.changes.sleep,
            launchGateSleep: sleepers.gate.sleep,
            usageSleep: usageSleeper.sleep,
            minuteTickSleep: minuteSleeper.sleep,
            restoreSleep: restoreSleeper.sleep,
            pulseSleep: pulseSleeper.sleep,
            notifier: attention.notifier,
            dockBadge: attention.badge,
            appActivity: attention.activity,
            urlOpener: attention.opener
        )
    }

    func restart() async throws -> AppModel {
        model.shutdown()
        model = makeModel()
        try await start()
        return model
    }

    /// Starts the model and waits for the login environment and the automatic restore.
    func start() async throws {
        model.start()
        let model = model
        try await waitUntil("login environment and restore") { model.loginEnvironment != nil && !model.isRestoring }
    }

    func folder(_ name: String) throws -> URL {
        let url = root.appendingPathComponent("projects").appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Starts a project session in `projects/<folderName>` the way a chosen folder does: remembered as a known
    /// project, in its resolved group, else the selected session's group.
    @discardableResult
    func newSession(_ folderName: String, openAs: AppModel.OpenAs = .tab) async throws -> String {
        let model = model
        let url = try folder(folderName)
        try await waitUntil("new session allowed") { model.canStartSession }
        return try #require(model.startProject(at: url, openAs: openAs))
    }

    /// Starts an independent session the way the Cmd+N sheet does.
    @discardableResult
    func newIndependent(_ name: String = "") async throws -> String {
        let model = model
        try await waitUntil("new session allowed") { model.canStartSession }
        model.openIndependent()
        let token = await model.startIndependent(name: name)
        return try #require(token)
    }

    /// Adds a group and renames it at once; the default names come from the test runner's bundle, where every
    /// numbered default reads the same.
    @discardableResult
    func addGroup(_ name: String) throws -> GroupID {
        let id = try #require(model.addGroup())
        #expect(model.rename(.group(id), to: name))
        return id
    }

    /// Sets Claude Code's terminal title the way SwiftTerm reports it; a session that never launched has no view.
    func setTitle(_ token: String, _ raw: String) {
        guard let session = model.session(token) else { return }
        if let view = session.terminalView {
            session.setTerminalTitle(source: view, title: raw)
        } else {
            session.titleChanged(raw)
        }
    }

    /// The current launch token of a session.
    func launchToken(of token: String) -> String {
        model.session(token)?.launchToken ?? token
    }

    /// The bridge helper's clock, so routed messages and the stub's own hooks order the same way.
    private func nextStamp() -> UInt64 {
        lastStamp = max(lastStamp + 1, clock_gettime_nsec_np(CLOCK_UPTIME_RAW))
        return lastStamp
    }

    /// Feeds a hook to a session's current launch the way the bridge does, with a rising stamp. The hook carries
    /// the launch's current Claude session id unless `sessionID` is given.
    func route(_ token: String, _ kind: HookEvent.Kind, toolUseID: String? = nil, sessionID: String? = nil) {
        let stamp = nextStamp()
        let id = sessionID ?? model.session(token)?.tracker?.currentSessionID ?? token
        let event = HookEvent(sessionID: id, cwd: nil, permissionMode: nil, kind: kind, toolUseID: toolUseID)
        model.deliver(RoutedMessage(token: launchToken(of: token), input: .hook(event, Stamp(nanoseconds: stamp))))
    }

    /// Feeds a status line snapshot whose five-hour window is `used` percent with its reset at `resetsAt`.
    func routeLimits(_ token: String, used: Double, resetsAt: Date) throws {
        let stamp = nextStamp()
        let json = """
        {"session_id":"\(launchToken(of: token))","rate_limits":{"five_hour":{"used_percentage":\(used),\
        "resets_at":\(resetsAt.timeIntervalSince1970)}}}
        """
        let snapshot = try StatusLineSnapshot.decode(Data(json.utf8))
        model.deliver(RoutedMessage(token: launchToken(of: token), input: .statusLine(snapshot, Stamp(nanoseconds: stamp))))
    }

    /// Feeds a status line snapshot that names the conversation's transcript, with an optional context fill.
    func routeTranscript(_ token: String, _ path: String, contextUsed: Double? = nil) throws {
        let stamp = nextStamp()
        let context = contextUsed.map { #","context_window":{"used_percentage":\#($0)}"# } ?? ""
        let json = #"{"session_id":"\#(launchToken(of: token))","transcript_path":"\#(path)"\#(context)}"#
        let snapshot = try StatusLineSnapshot.decode(Data(json.utf8))
        model.deliver(RoutedMessage(token: launchToken(of: token), input: .statusLine(snapshot, Stamp(nanoseconds: stamp))))
    }

    /// The recorded starts of the stub in `projects/<folderName>`, oldest first.
    func starts(in folderName: String) throws -> [[String]] {
        StubClaude.starts(in: try folder(folderName))
    }

    /// Waits until the stub in `folderName` has started `count` times and returns the last pid.
    @discardableResult
    func waitStarts(_ folderName: String, count: Int) async throws -> Int32 {
        let url = try folder(folderName)
        try await waitUntil("\(count) stub starts in \(folderName)") { StubClaude.pids(in: url).count >= count }
        return try #require(StubClaude.pids(in: url).last)
    }

    /// One probe tick that reports `status` for `pid`.
    func probe(_ pid: Int32, _ status: String) async throws {
        try writeAgents([(pid, status)])
        try await runProbeTick()
    }

    /// The pid the stub wrote for the session in `folderName` once its process started.
    func stubPID(in folderName: String) throws -> Int32? {
        let url = try folder(folderName).appendingPathComponent(StubClaude.pidFileName)
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return Int32(text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    func waitStarted(_ folderName: String) async throws -> Int32 {
        var pid: Int32?
        try await waitUntil("stub process in \(folderName)") {
            pid = try? stubPID(in: folderName)
            return pid != nil
        }
        return try #require(pid)
    }

    func writeAgents(_ entries: [(pid: Int32, status: String)]) throws {
        try writeAgents(entries.map { (pid: $0.pid, sessionID: "stub", status: $0.status) })
    }

    /// The agents list `claude agents --json` answers, with the Claude session id of each process.
    func writeAgents(_ entries: [(pid: Int32, sessionID: String, status: String)]) throws {
        let objects = entries.map { ["pid": Int($0.pid), "sessionId": $0.sessionID, "status": $0.status] as [String: Any] }
        let data = try JSONSerialization.data(withJSONObject: objects)
        try data.write(to: agentsFile, options: .atomic)
    }

    /// Fires the probe's sleep once and waits until the tick after it has finished.
    func runProbeTick() async throws {
        let sleeper = sleeper
        let before = sleeper.requests.count
        sleeper.fire()
        try await waitUntil("probe tick") { sleeper.requests.count > before }
    }

    /// Shuts the model down, makes sure every stub process is gone and removes the temp folder.
    func tearDown() async {
        scanner.answerAll(with: .mainFolderMissing)
        (lister as? ControlledLister)?.answerAll()
        picker.release()
        model.shutdown()
        let projects = root.appendingPathComponent("projects")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: projects.path)) ?? []
        let independentRoot = home.appendingPathComponent("claude-sessions")
        let independent = ((try? FileManager.default.contentsOfDirectory(atPath: independentRoot.path)) ?? []).compactMap {
            let url = independentRoot.appendingPathComponent($0).appendingPathComponent(StubClaude.pidFileName)
            return (try? String(contentsOf: url, encoding: .utf8)).flatMap {
                Int32($0.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
        let started = names.flatMap { name in
            (try? folder(name)).map { StubClaude.pids(in: $0) } ?? []
        }
        let pids = names.compactMap { try? stubPID(in: $0) } + independent + started
        try? await waitUntil("stub processes ended", timeout: .seconds(5)) {
            pids.allSatisfy { !SessionFiles.processIsAlive($0) }
        }
        for pid in pids where SessionFiles.processIsAlive(pid) {
            kill(pid, SIGKILL)
        }
        try? FileManager.default.removeItem(at: root)
    }
}

/// Runs `body` with a started harness and always tears it down.
@MainActor
func withHarness(
    live: Bool = false,
    store: WorkspaceStore = MemoryWorkspaceStore(),
    lister: FolderListing = FolderLister(),
    archiveStore: SessionArchiveStore = TransientSessionArchiveStore(),
    gitRunner: ErrorReportingCommandRunning = NotARepositoryGitRunner(),
    designPresenter: DesignWindowPresenting? = nil,
    appActivity: AppActivity? = nil,
    _ body: (AppHarness) async throws -> Void
) async throws {
    let harness = try AppHarness(
        live: live, store: store, lister: lister, archiveStore: archiveStore, gitRunner: gitRunner,
        designPresenter: designPresenter, appActivity: appActivity
    )
    do {
        try await harness.start()
        try await body(harness)
    } catch {
        await harness.tearDown()
        throw error
    }
    await harness.tearDown()
}
