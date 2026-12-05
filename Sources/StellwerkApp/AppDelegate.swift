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
        folderPicker: FolderPanel(windowIdentifier: AppDelegate.mainWindowIdentifier)
    )
    private var window: NSWindow?
    private var quitConfirmed = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        let hosting = NSHostingController(rootView: RootView(model: model))
        hosting.sizingOptions = []
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1100, height: 720),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.identifier = Self.mainWindowIdentifier
        window.title = L10n.string("app.window.title")
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = Theme.backgroundNS
        window.contentViewController = hosting
        window.contentMinSize = NSSize(width: 720, height: 460)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.setContentSize(NSSize(width: 1100, height: 720))
        window.center()
        window.setFrameAutosaveName("StellwerkMainWindow")
        window.makeKeyAndOrderFront(nil)
        self.window = window
        NSApp.activate()
        model.start()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if quitConfirmed || confirmEndingSession() {
            return .terminateNow
        }
        return .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.shutdown()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        confirmEndingSession()
    }

    /// True when no session runs or the user agreed to end it.
    private func confirmEndingSession() -> Bool {
        guard let session = model.session, session.processRunning else { return true }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L10n.string("quit.title")
        alert.informativeText = L10n.format("quit.message", session.folderName)
        alert.addButton(withTitle: L10n.string("quit.confirm"))
        alert.addButton(withTitle: L10n.string("quit.cancel"))
        let confirmed = alert.runModal() == .alertFirstButtonReturn
        quitConfirmed = confirmed
        return confirmed
    }
}
