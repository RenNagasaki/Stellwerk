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

/// One `AppModel` with its own temp folder, socket, store, clock and probe sleep. Only with `live` is a
/// `claude` (the stub) on the PATH, so only then do sessions start processes.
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
    let clock = TestClock()
    let sleeper = ManualSleeper()
    let environment: [String: String]
    let agentsFile: URL
    let files: SessionFiles
    let probeRunner: CommandRunning
    private(set) var model: AppModel
    private var stamp: UInt64 = 0

    init(live: Bool = false, store: WorkspaceStore = MemoryWorkspaceStore()) throws {
        // Short folder name: the socket path must stay below the 104 byte limit.
        let name = "stw-" + String(UUID().uuidString.prefix(8))
        root = FileManager.default.temporaryDirectory.appendingPathComponent(name, isDirectory: true)
        let fileManager = FileManager.default
        let stubDirectory = root.appendingPathComponent("bin", isDirectory: true)
        let configDirectory = root.appendingPathComponent("config", isDirectory: true)
        for directory in [stubDirectory, configDirectory, root.appendingPathComponent("projects")] {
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
        files = SessionFiles(directory: root.appendingPathComponent("s").path)
        probeRunner = live ? SpawnCommandRunner() : RecordingRunner()
        model = Self.makeModel(
            files: files, picker: picker, store: store, runner: probeRunner, clock: clock,
            environment: environment, sleeper: sleeper
        )
    }

    /// A new model on the same store and folders, as after an app restart.
    func makeModel() -> AppModel {
        Self.makeModel(
            files: files, picker: picker, store: store, runner: probeRunner, clock: clock,
            environment: environment, sleeper: sleeper
        )
    }

    private static func makeModel(
        files: SessionFiles,
        picker: QueuedFolderPicker,
        store: WorkspaceStore,
        runner: CommandRunning,
        clock: TestClock,
        environment: [String: String],
        sleeper: ManualSleeper
    ) -> AppModel {
        AppModel(
            files: files,
            helperPath: helperPath,
            folderPicker: picker,
            workspaceStore: store,
            probeRunner: runner,
            clock: { clock.now },
            loadEnvironment: { environment },
            probeSleep: sleeper.sleep
        )
    }

    func restart() async throws -> AppModel {
        model.shutdown()
        model = makeModel()
        try await start()
        return model
    }

    func start() async throws {
        model.start()
        let model = model
        try await waitUntil("login environment") { model.loginEnvironment != nil }
    }

    func folder(_ name: String) throws -> URL {
        let url = root.appendingPathComponent("projects").appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Starts a session through "New session" with the folder panel answering `folderName`.
    @discardableResult
    func newSession(_ folderName: String) async throws -> String {
        let model = model
        let before = Set(model.sessions.map(\.token))
        picker.queue.append(try folder(folderName))
        try await waitUntil("new session allowed") { model.canStartNewSession }
        model.chooseFolder()
        try await waitUntil("session in \(folderName)") { model.sessions.count == before.count + 1 }
        return try #require(model.sessions.first { !before.contains($0.token) }?.token)
    }

    /// Adds a group and renames it at once; the default names come from the test runner's bundle, where every
    /// numbered default reads the same.
    @discardableResult
    func addGroup(_ name: String) throws -> GroupID {
        let id = try #require(model.addGroup())
        #expect(model.rename(.group(id), to: name))
        return id
    }

    /// Sets Claude Code's terminal title the way SwiftTerm reports it.
    func setTitle(_ token: String, _ raw: String) {
        model.session(token)?.setTerminalTitle(source: LocalProcessTerminalView(frame: .zero), title: raw)
    }

    /// Feeds a hook to a session the way the bridge does, with a rising stamp.
    func route(_ token: String, _ kind: HookEvent.Kind, toolUseID: String? = nil) {
        stamp += 1
        let event = HookEvent(sessionID: token, cwd: nil, permissionMode: nil, kind: kind, toolUseID: toolUseID)
        model.session(token)?.receive(RoutedMessage(token: token, input: .hook(event, Stamp(nanoseconds: stamp))))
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
        let objects = entries.map { ["pid": Int($0.pid), "sessionId": "stub", "status": $0.status] as [String: Any] }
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
        model.shutdown()
        let projects = root.appendingPathComponent("projects")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: projects.path)) ?? []
        let pids = names.compactMap { try? stubPID(in: $0) }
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
    _ body: (AppHarness) async throws -> Void
) async throws {
    let harness = try AppHarness(live: live, store: store)
    do {
        try await harness.start()
        try await body(harness)
    } catch {
        await harness.tearDown()
        throw error
    }
    await harness.tearDown()
}
