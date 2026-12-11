import AppKit
import Observation
@testable import Stellwerk
import StellwerkCore

/// One ordered record of presenter and remover calls, shared by both fakes.
@MainActor
final class DesignEventLog {
    private(set) var events: [String] = []

    func append(_ event: String) {
        events.append(event)
    }
}

@MainActor
@Observable
final class FakeDesignPresenter: DesignWindowPresenting {
    struct Shown: Equatable {
        let location: DesignLinkLocation
        let title: String
        let opening: DesignOpening
    }

    @ObservationIgnored let log: DesignEventLog
    var keyLocation: DesignLinkLocation?
    /// What `closeAll` reports: false plays a web view that outlived the time limit.
    @ObservationIgnored var releasesWebViews = true
    @ObservationIgnored private(set) var shown: [Shown] = []
    @ObservationIgnored private(set) var raises = 0
    @ObservationIgnored private(set) var openings: [DesignOpening] = []

    init(log: DesignEventLog) {
        self.log = log
    }

    func show(_ location: DesignLinkLocation, title: String, opening: DesignOpening) {
        shown.append(Shown(location: location, title: title, opening: opening))
        log.append("show")
    }

    func closeAll() async -> Bool {
        log.append("closeAll")
        return releasesWebViews
    }

    func closeAllNow() {
        log.append("closeAllNow")
    }

    func reloadKey() {
        log.append("reloadKey")
    }

    func openKeyInBrowser() {
        log.append("openKeyInBrowser")
    }

    func raiseMainWindow() {
        raises += 1
    }

    func openingChanged(to opening: DesignOpening) {
        openings.append(opening)
    }
}

/// Answers `remove` with `result`; with `hold` the removal waits until `release`.
@MainActor
final class FakeDesignRemover: DesignWebDataRemoving {
    let log: DesignEventLog
    var result = true
    var hold = false
    private var waiter: CheckedContinuation<Void, Never>?

    init(log: DesignEventLog) {
        self.log = log
    }

    var isWaiting: Bool { waiter != nil }

    func remove() async -> Bool {
        log.append("remove")
        if hold {
            await withCheckedContinuation { waiter = $0 }
        }
        return result
    }

    func release() {
        hold = false
        waiter?.resume()
        waiter = nil
    }
}

/// A design window's content without a web view; counts the calls it gets.
@MainActor
final class FakeDesignContent: DesignContent {
    let location: DesignLinkLocation
    let view = NSView()
    private(set) var reloads = 0
    private(set) var browserOpens = 0
    private(set) var closes = 0

    init(location: DesignLinkLocation) {
        self.location = location
    }

    func reload() {
        reloads += 1
    }

    func openInBrowser() {
        browserOpens += 1
    }

    func close() {
        closes += 1
    }
}

/// The real `DesignWindows` with plain content, an off-screen main window and no activation. Every window is
/// closed by `tearDown`.
@MainActor
final class DesignWindowsFixture {
    let main: NSWindow
    private(set) var contents: [FakeDesignContent] = []
    private(set) var activated: [NSWindow] = []
    var liveWebViews = 0
    private(set) var sleeps = 0
    private(set) var windows: DesignWindows!

    init() {
        _ = NSApplication.shared
        main = NSWindow(
            contentRect: NSRect(x: -20000, y: -20000, width: 400, height: 300),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        main.identifier = AppDelegate.mainWindowIdentifier
        main.title = "Stellwerk"
        main.isReleasedWhenClosed = false
        main.tabbingMode = .disallowed
        main.orderFront(nil)
        let tabbing = "stellwerk.test." + UUID().uuidString
        windows = DesignWindows(
            makeContent: { [unowned self] location in
                let content = FakeDesignContent(location: location)
                contents.append(content)
                return content
            },
            mainWindow: { [unowned self] in main },
            tabbingIdentifier: tabbing,
            homeDirectory: "/Users/example",
            liveWebViews: { [unowned self] in liveWebViews },
            activate: { [unowned self] window in activated.append(window) },
            sleep: { [unowned self] _ in await MainActor.run { sleeps += 1 } }
        )
    }

    func location(_ name: String) -> DesignLinkLocation {
        DesignLinkLocation(root: "/tmp/stellwerk-design-test/\(name)", excludeFile: nil)
    }

    func show(_ name: String, _ opening: DesignOpening) {
        windows.show(location(name), title: "\(name) - Design", opening: opening)
    }

    func window(_ name: String) -> NSWindow? {
        windows.window(for: location(name).root)
    }

    func content(_ name: String) -> FakeDesignContent? {
        contents.last { $0.location == location(name) }
    }

    func becomeKey(_ window: NSWindow) {
        windows.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification, object: window))
    }

    func resignKey(_ window: NSWindow) {
        windows.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification, object: window))
    }

    func tearDown() {
        windows.closeAllNow()
        main.close()
    }
}
