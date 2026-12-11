import AppKit
import Observation
import StellwerkCore

/// Shows and closes design windows. `AppModel` decides what to show; the presenter owns the windows.
@MainActor
protocol DesignWindowPresenting: AnyObject {
    /// The link folder of the key design window or tab; nil while no design is key.
    var keyLocation: DesignLinkLocation? { get }
    /// A second `show` for the same root selects its tab or window wherever it is.
    func show(_ location: DesignLinkLocation, title: String, opening: DesignOpening)
    /// Closes every design window; true when every web view was released within the time limit.
    @discardableResult
    func closeAll() async -> Bool
    func closeAllNow()
    func reloadKey()
    func openKeyInBrowser()
    /// Selects the Sessions tab and brings the main window to the front.
    func raiseMainWindow()
    /// The saved setting; tab mode leaves the main window once it is off and no design is in its group.
    func openingChanged(to opening: DesignOpening)
}

/// What a design window shows: the real page, or a plain view in tests.
@MainActor
protocol DesignContent: AnyObject {
    var view: NSView { get }
    func reload()
    func openInBrowser()
    /// The window closed; the content lets go of its view so the web view can be released.
    func close()
}

/// One AppKit window per link folder, never restored. In tab mode a design joins the main window's tab group.
@MainActor
@Observable
final class DesignWindows: NSObject, DesignWindowPresenting, NSWindowDelegate {
    static let windowIdentifier = NSUserInterfaceItemIdentifier("design")
    static let releaseLimit: Duration = .seconds(2)
    static let releasePoll: Duration = .milliseconds(100)

    private(set) var keyLocation: DesignLinkLocation?

    private struct Entry {
        let window: NSWindow
        let content: DesignContent
        let location: DesignLinkLocation
    }

    @ObservationIgnored private var entries: [String: Entry] = [:]
    @ObservationIgnored private let makeContent: @MainActor (DesignLinkLocation) -> DesignContent
    @ObservationIgnored private let mainWindow: @MainActor () -> NSWindow?
    @ObservationIgnored private let tabbingIdentifier: String
    @ObservationIgnored private let activate: @MainActor (NSWindow) -> Void
    @ObservationIgnored private let homeDirectory: String
    @ObservationIgnored private let liveWebViews: @MainActor () -> Int
    @ObservationIgnored private let sleep: ActivityProbeService.Sleep

    init(
        makeContent: @escaping @MainActor (DesignLinkLocation) -> DesignContent,
        mainWindow: @escaping @MainActor () -> NSWindow?,
        tabbingIdentifier: String,
        homeDirectory: String,
        liveWebViews: @escaping @MainActor () -> Int,
        activate: @escaping @MainActor (NSWindow) -> Void = { $0.makeKeyAndOrderFront(nil) },
        sleep: @escaping ActivityProbeService.Sleep = ActivityProbeService.taskSleep
    ) {
        self.makeContent = makeContent
        self.mainWindow = mainWindow
        self.tabbingIdentifier = tabbingIdentifier
        self.homeDirectory = homeDirectory
        self.liveWebViews = liveWebViews
        self.activate = activate
        self.sleep = sleep
    }

    var openRoots: [String] {
        entries.keys.sorted()
    }

    func window(for root: String) -> NSWindow? {
        entries[ProjectPath.standardize(root)]?.window
    }

    func show(_ location: DesignLinkLocation, title: String, opening: DesignOpening) {
        if let entry = entries[location.root] {
            select(entry.window)
            return
        }
        let content = makeContent(location)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1100, height: 760),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.identifier = Self.windowIdentifier
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = Theme.backgroundNS
        window.title = title
        window.subtitle = PathDisplay.abbreviate(location.root, home: homeDirectory)
        window.contentView = content.view
        window.contentMinSize = NSSize(width: 480, height: 320)
        window.tabbingIdentifier = tabbingIdentifier
        window.delegate = self
        entries[location.root] = Entry(window: window, content: content, location: location)

        switch opening {
        case .window:
            window.tabbingMode = .disallowed
            window.center()
            activate(window)
        case .tab:
            window.tabbingMode = .preferred
            guard let main = mainWindow() else {
                window.center()
                activate(window)
                return
            }
            main.tabbingIdentifier = tabbingIdentifier
            main.tabbingMode = .preferred
            main.tab.title = L10n.string("design.sessionsTab")
            main.addTabbedWindow(window, ordered: .above)
            // A window added to a tab group is not selected by itself.
            window.tabGroup?.selectedWindow = window
            activate(window)
        }
    }

    private func select(_ window: NSWindow) {
        if let group = window.tabGroup, group.windows.count > 1, group.selectedWindow !== window {
            group.selectedWindow = window
        }
        activate(window)
    }

    func closeAll() async -> Bool {
        closeAllNow()
        var waited: Duration = .zero
        while liveWebViews() > 0, waited < Self.releaseLimit {
            await sleep(Self.releasePoll)
            waited += Self.releasePoll
        }
        return liveWebViews() == 0
    }

    func closeAllNow() {
        for entry in entries.values {
            entry.window.close()
        }
        for root in entries.keys {
            release(root)
        }
    }

    func reloadKey() {
        keyEntry?.content.reload()
    }

    func openKeyInBrowser() {
        keyEntry?.content.openInBrowser()
    }

    func raiseMainWindow() {
        guard let main = mainWindow() else { return }
        if let group = main.tabGroup, group.windows.count > 1, group.selectedWindow !== main {
            group.selectedWindow = main
        }
        activate(main)
    }

    func openingChanged(to opening: DesignOpening) {
        guard opening == .window, let main = mainWindow(), main.tabbingMode != .disallowed else { return }
        let holdsDesign = (main.tabbedWindows ?? []).contains { $0 !== main && $0.identifier == Self.windowIdentifier }
        if !holdsDesign {
            main.tabbingMode = .disallowed
        }
    }

    private var keyEntry: Entry? {
        guard let keyLocation else { return nil }
        return entries[keyLocation.root]
    }

    private func entry(of window: NSWindow) -> (root: String, entry: Entry)? {
        entries.first { $0.value.window === window }.map { ($0.key, $0.value) }
    }

    private func release(_ root: String) {
        guard let entry = entries.removeValue(forKey: root) else { return }
        entry.window.delegate = nil
        entry.window.contentView = nil
        entry.content.close()
        if keyLocation?.root == root {
            keyLocation = nil
        }
    }

    // MARK: NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, let found = entry(of: window) else { return }
        release(found.root)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, let found = entry(of: window) else { return }
        keyLocation = found.entry.location
    }

    func windowDidResignKey(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, let found = entry(of: window),
              keyLocation?.root == found.root
        else { return }
        keyLocation = nil
    }
}
