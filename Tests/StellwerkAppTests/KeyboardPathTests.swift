import Foundation
@testable import Stellwerk
import StellwerkCore
import Testing

@Suite("Keyboard paths: out of and into the terminal, Group menu target")
@MainActor
struct KeyboardPathTests {
    @Test("Cmd+L opens a collapsed sidebar and focuses search when there is no session")
    func sessionListWithoutSessions() async throws {
        try await withHarness { h in
            h.model.toggleLeftSidebar()
            #expect(h.model.workspace.state.leftCollapsed)

            h.model.focusSessionList()

            #expect(!h.model.workspace.state.leftCollapsed)
            #expect(h.model.searchFocusRequested)
            #expect(!h.model.sessionListFocusRequested)
        }
    }

    @Test("Cmd+L focuses the session list when sessions exist")
    func sessionListWithSessions() async throws {
        try await withHarness { h in
            _ = try await h.newSession("a")

            h.model.focusSessionList()

            #expect(h.model.sessionListFocusRequested)
            #expect(!h.model.searchFocusRequested)
        }
    }

    @Test("Cmd+Return needs a terminal view: a session without one cannot take the focus")
    func noTerminalNoFocus() async throws {
        try await withHarness { h in
            _ = try await h.newSession("a")
            #expect(!h.model.canFocusTerminal)

            h.model.focusTerminal()

            #expect(h.model.terminalFocusRequest == 0)
        }
    }

    @Test("Cmd+Return from the overview shows the selected session as a tab and focuses its terminal")
    func focusTerminalFromOverview() async throws {
        try await withHarness(live: true) { h in
            let shop = try h.addGroup("Shop")
            let a = try await h.newSession("a")
            _ = try await h.waitStarts("a", count: 1)
            h.model.setArrangement(.overview)
            h.model.sidebarHoldsFocus = true
            h.model.focusedGroup = shop
            #expect(h.model.selectedToken == a)
            #expect(h.model.canFocusTerminal)

            h.model.focusTerminal()

            #expect(h.model.workspace.state.arrangement == .tabs)
            #expect(h.model.selectedToken == a)
            #expect(h.model.terminalFocusRequest == 1)
            #expect(!h.model.sidebarHoldsFocus)
            #expect(h.model.focusedGroup == nil)
        }
    }

    @Test("Cmd+Return does nothing while a modal is open")
    func focusTerminalBlockedByModal() async throws {
        try await withHarness(live: true) { h in
            let a = try await h.newSession("a")
            _ = try await h.waitStarts("a", count: 1)
            h.model.requestRename(.session(a))
            #expect(!h.model.canFocusTerminal)

            h.model.focusTerminal()

            #expect(h.model.terminalFocusRequest == 0)
            h.model.cancelRename()
            #expect(h.model.canFocusTerminal)
        }
    }

    @Test("the Group menu acts on the focused group header, else on the selected session's bucket")
    func menuBucket() async throws {
        try await withHarness { h in
            #expect(h.model.menuBucket == nil)
            let shop = try h.addGroup("Shop")
            let other = try h.addGroup("Other")
            let a = try await h.newSession("a")
            h.model.moveSession(a, to: .group(other))
            #expect(h.model.menuBucket == .group(other))

            h.model.focusedGroup = shop
            #expect(h.model.menuBucket == .group(shop))

            h.model.dissolveGroup(shop)
            #expect(h.model.menuBucket == .group(other))
        }
    }
}
