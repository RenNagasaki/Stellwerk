import AppKit
import StellwerkCore
import SwiftUI

/// Owns the single window. The window is built in AppKit so closing it can ask for confirmation.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    static let mainWindowIdentifier = NSUserInterfaceItemIdentifier("main")

    let model = AppModel(
        files: SessionFiles(),
        helperPath: Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/stellwerk-bridge").path,
        folderPicker: FolderPanel(windowIdentifier: AppDelegate.mainWindowIdentifier),
        workspaceStore: AppDelegate.makeWorkspaceStore(),
        probeRunner: SpawnCommandRunner(),
        clock: { Date() },
        homeDirectory: FileManager.default.homeDirectoryForCurrentUser,
        folderScanner: FolderScanner(),
        folderLister: FolderLister(),
        timeZone: .current,
        archiveStore: AppDelegate.makeArchiveStore(),
        snapshotsRoot: AppDelegate.snapshotsRoot,
        gitRunner: SpawnCommandRunner()
    )
    private var window: NSWindow?
    private var quitConfirmed = false
    private var keyMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let hosting = NSHostingController(rootView: RootView(model: model))
        hosting.sizingOptions = []
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1280, height: 780),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.identifier = Self.mainWindowIdentifier
        window.title = L10n.string("app.window.title")
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = Theme.backgroundNS
        window.tabbingMode = .disallowed
        window.contentViewController = hosting
        window.contentMinSize = NSSize(width: RootView.minimumWidth, height: 520)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.setContentSize(NSSize(width: 1280, height: 780))
        window.center()
        window.setFrameAutosaveName("StellwerkMainWindow")
        window.makeKeyAndOrderFront(nil)
        self.window = window
        installSessionSwitchKeys()
        NSApp.activate()
        model.start()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if quitConfirmed || confirmEndingSessions() {
            return .terminateNow
        }
        return .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
        }
        model.shutdown()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        confirmEndingSessions()
    }

    /// True when no session is live or the user agreed to end them all. Asked once for quit and window close.
    private func confirmEndingSessions() -> Bool {
        let live = model.liveCount
        guard live > 0 else { return true }
        let texts = QuitAlert.texts(live: live)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = texts.title
        alert.informativeText = texts.message
        alert.addButton(withTitle: L10n.string("quit.confirm"))
        alert.addButton(withTitle: L10n.string("common.cancel"))
        let confirmed = alert.runModal() == .alertFirstButtonReturn
        quitConfirmed = confirmed
        return confirmed
    }

    /// A focused terminal would encode Ctrl+Tab for the PTY, so the switch keys are taken before it sees them.
    private func installSessionSwitchKeys() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let step = SessionSwitchKey.step(for: event) else { return event }
            MainActor.assumeIsolated {
                switch step {
                case .next: self?.model.selectNext()
                case .previous: self?.model.selectPrevious()
                }
            }
            return nil
        }
    }

    /// Workspace file under Application Support; without that folder the app runs on defaults it never saves.
    private static func makeWorkspaceStore() -> WorkspaceStore {
        guard let directory = try? FileWorkspaceStore.defaultDirectory() else {
            return TransientWorkspaceStore()
        }
        return FileWorkspaceStore(directory: directory)
    }

    /// sessions.json next to workspace.json; without that folder the archive lives in memory only.
    private static func makeArchiveStore() -> SessionArchiveStore {
        guard let directory = try? FileWorkspaceStore.defaultDirectory() else {
            return TransientSessionArchiveStore()
        }
        return FileSessionArchiveStore(directory: directory)
    }

    private static var snapshotsRoot: URL {
        let base = (try? FileWorkspaceStore.defaultDirectory())
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("Stellwerk", isDirectory: true)
        return base.appendingPathComponent("snapshots", isDirectory: true)
    }
}

/// Texts of the confirmation before quitting with live sessions.
enum QuitAlert {
    static func texts(live: Int) -> (title: String, message: String) {
        (
            L10n.plural("quit.title", live),
            L10n.plural("quit.message", live) + "\n\n" + L10n.string("quit.restoreHint")
        )
    }
}

enum SessionSwitchKey {
    enum Step {
        case next
        case previous
    }

    private static let tabKeyCode: UInt16 = 48

    /// Ctrl+Tab and Ctrl+Shift+Tab, with no other modifier.
    static func step(for event: NSEvent) -> Step? {
        guard event.keyCode == tabKeyCode else { return nil }
        let flags = event.modifierFlags.intersection([.control, .shift, .option, .command])
        switch flags {
        case [.control]: return .next
        case [.control, .shift]: return .previous
        default: return nil
        }
    }
}

private struct TransientWorkspaceStore: WorkspaceStore {
    var isReadOnly: Bool { true }

    func load() -> WorkspaceState {
        WorkspaceState()
    }

    func save(_ state: WorkspaceState) throws {}
}
