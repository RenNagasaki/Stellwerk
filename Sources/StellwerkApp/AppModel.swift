import Foundation
import Observation
import StellwerkCore

/// App-wide state: temp folder, bridge server, login environment and the one session.
@MainActor
@Observable
final class AppModel {
    private(set) var loginEnvironment: [String: String]?
    private(set) var session: SessionController?
    private(set) var isPickingFolder = false

    @ObservationIgnored private let files: SessionFiles
    @ObservationIgnored private let helperPath: String
    @ObservationIgnored private let folderPicker: FolderPicking
    @ObservationIgnored private var server: BridgeServer?
    @ObservationIgnored private var bridgeFailure: String?
    @ObservationIgnored private var messageTask: Task<Void, Never>?
    @ObservationIgnored private var started = false

    init(files: SessionFiles, helperPath: String, folderPicker: FolderPicking) {
        self.files = files
        self.helperPath = helperPath
        self.folderPicker = folderPicker
    }

    var canStartNewSession: Bool {
        loginEnvironment != nil && !isPickingFolder && !(session?.processRunning ?? false)
    }

    func start() {
        guard !started else { return }
        started = true
        startBridge()
        Task {
            loginEnvironment = await LoginEnvironment.load()
            chooseFolder()
        }
    }

    func chooseFolder() {
        guard canStartNewSession else { return }
        isPickingFolder = true
        Task {
            let folder = await folderPicker.pickFolder()
            isPickingFolder = false
            if let folder {
                startSession(in: folder)
            }
        }
    }

    func shutdown() {
        session?.shutdown()
        messageTask?.cancel()
        server?.stop()
        files.removeOwnFiles()
    }

    private func startBridge() {
        do {
            try files.prepareDirectory()
            files.removeStale()
            let server = try BridgeServer(socketPath: files.socketPath)
            self.server = server
            messageTask = Task { [weak self] in
                for await message in server.messages {
                    self?.session?.receive(message)
                }
            }
        } catch {
            bridgeFailure = String(describing: error)
        }
    }

    private func startSession(in folder: URL) {
        guard let environment = loginEnvironment, !(session?.processRunning ?? false) else { return }
        session?.shutdown()
        session = SessionController(
            token: UUID().uuidString.lowercased(),
            folder: folder,
            environment: environment,
            files: files,
            helperPath: helperPath,
            bridge: bridgeAvailability
        )
    }

    private var bridgeAvailability: SessionController.Bridge {
        if let bridgeFailure {
            return .unavailable(bridgeFailure)
        }
        guard FileManager.default.isExecutableFile(atPath: helperPath) else {
            return .unavailable(helperPath)
        }
        return .available
    }
}
