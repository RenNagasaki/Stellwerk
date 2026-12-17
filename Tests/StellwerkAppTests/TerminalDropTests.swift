import AppKit
import Foundation
import Testing
@testable import Stellwerk

@MainActor
@Suite("Terminal file drop")
struct TerminalDropTests {
    private final class Board {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("stellwerk-test-\(UUID().uuidString)"))

        init(_ fill: (NSPasteboard) -> Void) {
            pasteboard.clearContents()
            fill(pasteboard)
        }

        deinit {
            pasteboard.releaseGlobally()
        }
    }

    private static func files(_ paths: String...) -> Board {
        Board { $0.writeObjects(paths.map { URL(fileURLWithPath: $0) as NSURL }) }
    }

    @Test("file URLs of a live session give their escaped paths, in order")
    func fileURLs() {
        let board = Self.files("/tmp/Screen Shot.png", "/tmp/a.png")
        #expect(TerminalDrop.text(from: board.pasteboard, isLive: true) == #"/tmp/Screen\ Shot.png /tmp/a.png "#)
    }

    @Test("a session that does not run refuses file URLs")
    func notLive() {
        let board = Self.files("/tmp/a.png")
        #expect(TerminalDrop.text(from: board.pasteboard, isLive: false) == nil)
    }

    @Test("a session reference, plain text or a web URL is refused")
    func nonFileDrags() {
        let reference = Board {
            $0.setData(Data("{}".utf8), forType: NSPasteboard.PasteboardType("stellwerk.session-reference"))
        }
        let text = Board { $0.setString("rm -rf /\n", forType: .string) }
        let web = Board { $0.writeObjects([URL(string: "https://example.org/a.png")! as NSURL]) }
        #expect(TerminalDrop.text(from: reference.pasteboard, isLive: true) == nil)
        #expect(TerminalDrop.text(from: text.pasteboard, isLive: true) == nil)
        #expect(TerminalDrop.text(from: web.pasteboard, isLive: true) == nil)
    }

    @Test("a file whose path holds a line break is left out, so the drop is refused")
    func lineBreakPath() {
        let board = Self.files("/tmp/a\nb.png")
        #expect(TerminalDrop.text(from: board.pasteboard, isLive: true) == nil)
    }

    @Test("the terminal registers only file URLs as drag type")
    func registeredTypes() async throws {
        try await withHarness(live: true) { h in
            let token = try await h.newSession("alpha")
            _ = try await h.waitStarted("alpha")
            let view = try #require(h.model.session(token)?.terminalView)
            #expect(view.registeredDraggedTypes == [.fileURL])
        }
    }

    @Test("a file drop on a terminal that is not selected selects its session; a session reference does nothing")
    func dropSelects() async throws {
        try await withHarness(live: true) { h in
            let model = h.model
            let alpha = try await h.newSession("alpha")
            _ = try await h.waitStarted("alpha")
            let beta = try await h.newSession("beta")
            #expect(model.selectedToken == beta)
            let view = try #require(model.session(alpha)?.terminalView)
            let host = TerminalHostView()
            host.configure(
                isSelected: false, mayTakeFocus: true, focusRequest: 0,
                isLive: { model.isLive(alpha) }, onActivate: { model.terminalActivated(alpha) }
            )
            host.attach(view)
            try await waitUntil("alpha runs") { model.isLive(alpha) }

            let reference = Board {
                $0.setData(Data("{}".utf8), forType: NSPasteboard.PasteboardType("stellwerk.session-reference"))
            }
            #expect(view.performDrop(from: reference.pasteboard) == false)
            #expect(model.selectedToken == beta)

            let shot = Self.files("/tmp/shot.png")
            #expect(view.performDrop(from: shot.pasteboard))
            #expect(model.selectedToken == alpha)
            host.detach()
        }
    }
}
