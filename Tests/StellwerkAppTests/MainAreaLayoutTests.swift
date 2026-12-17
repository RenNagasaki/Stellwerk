import AppKit
@testable import Stellwerk
import StellwerkCore
import SwiftUI
import Testing

/// Tabs and side by side in an offscreen window: the terminal takes all height below the bars.
@Suite("Main area layout", .serialized)
@MainActor
struct MainAreaLayoutTests {
    private static let tabBarHeight: CGFloat = 40
    /// Header, tab bar and borders together stay well below this.
    private static let chromeLimit: CGFloat = 160

    private func terminalFrame(of token: String, in model: AppModel) throws -> NSRect? {
        let view = try #require(model.session(token)?.terminalView)
        guard view.window != nil else { return nil }
        return view.convert(view.bounds, to: nil)
    }

    @Test(
        "The terminal fills the height below the tab bar",
        arguments: [
            [NSSize(width: 1200, height: 900)],
            [NSSize(width: 2400, height: 1800), NSSize(width: 1200, height: 800)],
        ]
    )
    func terminalFillsHeight(sizes: [NSSize]) async throws {
        try await withHarness(live: true) { h in
            let token = try await h.newSession("a")
            let session = try #require(h.model.session(token))
            let first = try #require(sizes.first)
            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: first), styleMask: [.titled, .resizable],
                backing: .buffered, defer: false
            )
            window.contentView = NSHostingView(rootView: TabsView(model: h.model, session: session))
            window.orderBack(nil)
            defer { window.orderOut(nil) }

            for size in sizes {
                window.setContentSize(size)
                try await waitUntil("terminal laid out in \(size)") {
                    window.contentView?.layoutSubtreeIfNeeded()
                    guard let frame = try? terminalFrame(of: token, in: h.model) else { return false }
                    return frame.height > size.height - Self.chromeLimit
                }
                let frame = try #require(try terminalFrame(of: token, in: h.model))
                #expect(frame.minY == 0)
                #expect(frame.height > size.height - Self.chromeLimit - Self.tabBarHeight)
            }
        }
    }

    @Test("Side by side: the pane terminal fills the height below the controls")
    func sideBySideTerminalFillsHeight() async throws {
        try await withHarness(live: true) { h in
            let token = try await h.newSession("a")
            h.model.setArrangement(.sideBySide)
            let size = NSSize(width: 1200, height: 900)
            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false
            )
            window.contentView = NSHostingView(rootView: SideBySideView(model: h.model))
            window.orderBack(nil)
            defer { window.orderOut(nil) }

            try await waitUntil("pane terminal laid out") {
                window.contentView?.layoutSubtreeIfNeeded()
                return (try? terminalFrame(of: token, in: h.model)) != nil
            }
            window.contentView?.layoutSubtreeIfNeeded()
            let frame = try #require(try terminalFrame(of: token, in: h.model))
            #expect(frame.height > size.height - Self.chromeLimit - Self.tabBarHeight)
        }
    }
}
