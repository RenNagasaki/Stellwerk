import AppKit
import StellwerkCore
import SwiftUI

/// Owns the main window and the design windows. The main window is built in AppKit so closing it can ask for
/// confirmation; closing it quits, design windows never keep the app alive.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    nonisolated static let mainWindowIdentifier = NSUserInterfaceItemIdentifier("main")
    static let tabbingIdentifier = "stellwerk.main"

    let model: AppModel
    private let designWindows: DesignWindows
    private var quit: DesignQuit!
    private var window: NSWindow?
    private var keyMonitor: Any?

    override init() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let urlOpener = WorkspaceURLOpener()
        let registry = DesignWebViewRegistry()
        designWindows = DesignWindows(
            makeContent: { location in
                DesignPage(location: location, urlOpener: urlOpener, registry: registry, homeDirectory: home.path)
            },
            mainWindow: { NSApp.windows.first { $0.identifier == AppDelegate.mainWindowIdentifier } },
            tabbingIdentifier: AppDelegate.tabbingIdentifier,
            homeDirectory: home.path,
            liveWebViews: { registry.liveCount }
        )
        model = AppModel(
            files: SessionFiles(),
            helperPath: Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/stellwerk-bridge").path,
            folderPicker: FolderPanel(windowIdentifier: AppDelegate.mainWindowIdentifier),
            workspaceStore: AppDelegate.makeWorkspaceStore(),
            probeRunner: SpawnCommandRunner(),
            clock: { Date() },
            homeDirectory: home,
            folderScanner: FolderScanner(),
            folderLister: FolderLister(),
            timeZone: .current,
            archiveStore: AppDelegate.makeArchiveStore(),
            snapshotsRoot: AppDelegate.snapshotsRoot,
            gitRunner: SpawnCommandRunner(),
            designPresenter: designWindows,
            designDataRemover: DesignWebDataRemover(registry: registry),
            urlOpener: urlOpener
        )
        super.init()
        quit = DesignQuit(
            confirm: { [weak self] in self?.confirmEndingSessions() ?? true },
            terminate: { NSApp.terminate(nil) },
            presenter: designWindows
        )
    }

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
        quit.shouldTerminate() ? .terminateNow : .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
        }
        model.shutdown()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        quit.mainWindowShouldClose()
    }

    /// True when no session is working or the user agreed to cut their turns. Asked once for quit and window close.
    private func confirmEndingSessions() -> Bool {
        guard let texts = QuitAlert.texts(working: model.workingCount) else { return true }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = texts.title
        alert.informativeText = texts.message
        alert.addButton(withTitle: L10n.string("quit.confirm"))
        alert.addButton(withTitle: L10n.string("common.cancel"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// A focused terminal would encode Ctrl+Tab for the PTY, so the switch keys are taken before it sees them.
    private func installSessionSwitchKeys() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let step = SessionSwitchKey.step(for: event, in: event.window?.identifier) else { return event }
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

/// Texts of the confirmation before quitting while sessions work; nil when none works, so no dialog is shown.
enum QuitAlert {
    static func texts(working: Int) -> (title: String, message: String)? {
        guard working > 0 else { return nil }
        return (
            L10n.plural("quit.title", working),
            L10n.plural("quit.message", working) + "\n\n" + L10n.string("quit.restoreHint")
        )
    }
}

enum SessionSwitchKey {
    enum Step {
        case next
        case previous
    }

    private static let tabKeyCode: UInt16 = 48

    /// Ctrl+Tab and Ctrl+Shift+Tab, with no other modifier, in the main window; a design tab leaves them to AppKit.
    static func step(for event: NSEvent, in window: NSUserInterfaceItemIdentifier?) -> Step? {
        step(keyCode: event.keyCode, flags: event.modifierFlags, in: window)
    }

    static func step(keyCode: UInt16, flags: NSEvent.ModifierFlags, in window: NSUserInterfaceItemIdentifier?) -> Step? {
        guard window == AppDelegate.mainWindowIdentifier, keyCode == tabKeyCode else { return nil }
        let flags = flags.intersection([.control, .shift, .option, .command])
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
