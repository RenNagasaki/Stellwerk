import Foundation
@testable import Stellwerk
import StellwerkCore
import Testing

@Suite("Side by side, layouts and the workspace file")
@MainActor
struct SideBySideTests {
    @Test("columns and rows clamp: 1...12 columns, rows only while the page holds at most 12 panes")
    func clamping() async throws {
        try await withHarness { h in
            let split = h.model.split
            split.editLayout { $0.columns = 13 }
            #expect(split.layout.columns == 12)
            split.editLayout { $0.rows = 2 }
            #expect(split.layout.rows == 1)
            split.editLayout { $0.columns = 0 }
            #expect(split.layout.columns == 1)
            split.editLayout { $0.rows = 4 }
            #expect(split.layout.rows == 3)
            split.editLayout { $0.columns = 5 }
            #expect((split.layout.columns, split.layout.rows) == (5, 2))
        }
    }

    @Test("equal widths is a switch of the shown layout")
    func equalWidths() async throws {
        try await withHarness { h in
            #expect(h.model.split.layout.equalWidths)
            h.model.split.editLayout { $0.equalWidths = false }
            #expect(!h.model.split.layout.equalWidths)
            #expect(h.model.split.allOpenLayout.equalWidths == false)
        }
    }

    @Test("pages of columns x rows; next and previous stop at the ends and only work in side by side")
    func pages() async throws {
        try await withHarness { h in
            var tokens: [String] = []
            for name in ["a", "b", "c", "d", "e"] {
                tokens.append(try await h.newSession(name))
            }
            h.model.split.editLayout { $0.columns = 2 }
            #expect(h.model.splitPages == [[tokens[0], tokens[1]], [tokens[2], tokens[3]], [tokens[4]]])
            #expect(!h.model.canShowNextPage)

            h.model.setArrangement(.sideBySide)
            #expect(h.model.splitPageIndex == 0)
            #expect(!h.model.canShowPreviousPage)
            h.model.showNextPage()
            h.model.showNextPage()
            #expect(h.model.splitPageIndex == 2)
            #expect(!h.model.canShowNextPage)
            h.model.showNextPage()
            #expect(h.model.splitPageIndex == 2)
            h.model.showPreviousPage()
            #expect(h.model.splitPageIndex == 1)

            h.model.split.editLayout { $0.rows = 2 }
            #expect(h.model.splitPages.count == 2)
            #expect(h.model.splitPageIndex == 1)
            h.model.split.editLayout { $0.columns = 6 }
            #expect(h.model.splitPages.count == 1)
            #expect(h.model.splitPageIndex == 0)
        }
    }

    @Test("open as column beside: after the focused pane, arrangement side by side, its page shown")
    func openBeside() async throws {
        try await withHarness { h in
            let shop = try h.addGroup("Shop")
            let a = try await h.newSession("a")
            let b = try await h.newSession("b")
            let c = try await h.newSession("c")
            h.model.moveSession(a, to: .group(shop))
            h.model.moveSession(b, to: .group(shop))
            h.model.showSideBySide(.group(shop))
            #expect(h.model.splitTokens == [a, b])
            h.model.select(a)
            h.model.split.editLayout { $0.columns = 1 }
            h.model.openAsColumnBeside(c)
            #expect(h.model.splitTokens == [a, c, b])
            #expect(h.model.selectedToken == c)
            #expect(h.model.splitPageIndex == 1)
            h.model.closeColumn(a)
            #expect(h.model.splitTokens == [c, b])
            h.model.insertColumn(a, after: nil)
            #expect(h.model.splitTokens == [a, c, b])
            #expect(h.model.splitPageIndex == 0)
        }
    }

    @Test("All side by side: a temporary one-row layout of the group, also for Ungrouped")
    func allSideBySide() async throws {
        try await withHarness { h in
            let shop = try h.addGroup("Shop")
            let a = try await h.newSession("a")
            let b = try await h.newSession("b")
            let c = try await h.newSession("c")
            h.model.moveSession(b, to: .group(shop))
            h.model.moveSession(c, to: .group(shop))

            h.model.showSideBySide(.group(shop))
            #expect(h.model.workspace.state.arrangement == .sideBySide)
            #expect(h.model.split.choice == .temporary)
            #expect(h.model.split.layout.source == .group(shop))
            #expect((h.model.split.layout.columns, h.model.split.layout.rows) == (2, 1))
            #expect(h.model.splitTokens == [b, c])
            #expect(h.model.split.stickyToken == c)

            h.model.showSideBySide(.ungrouped)
            #expect(h.model.split.layout.source == .ungrouped)
            #expect(h.model.split.layout.columns == 1)
            #expect(h.model.splitTokens == [a])
            #expect(h.model.workspace.state.activeLayoutID == nil)

            h.model.split.pick(.allOpen)
            #expect(h.model.split.temporaryLayout == nil)
            #expect(h.model.splitTokens == [a, b, c])
        }
    }

    @Test("save, pick, rename and delete a layout")
    func savedLayouts() async throws {
        try await withHarness { h in
            let shop = try h.addGroup("Shop")
            let a = try await h.newSession("a")
            let b = try await h.newSession("b")
            h.model.moveSession(b, to: .group(shop))
            h.model.setArrangement(.sideBySide)
            h.model.split.editLayout { $0.columns = 3 }
            h.model.split.insert(a, after: b)

            #expect(!h.model.split.save(name: "  ", source: .allOpen))
            #expect(h.model.split.save(name: "Shop only", source: .group(shop)))
            let saved = try #require(h.model.workspace.state.layouts.first)
            #expect(saved.name == "Shop only")
            #expect((saved.columns, saved.rows, saved.source) == (3, 1, .group(shop)))
            #expect(h.model.split.choice == .saved(saved.id))
            #expect(h.model.splitTokens == [b, a])

            h.model.split.editLayout { $0.columns = 4 }
            #expect(h.model.workspace.state.layouts.first?.columns == 4)
            #expect(h.model.split.allOpenLayout.columns == 3)

            #expect(h.model.split.renameActive(to: "Shop"))
            #expect(!h.model.split.renameActive(to: ""))
            #expect(h.model.workspace.state.layouts.map(\.name) == ["Shop"])

            h.model.split.pick(.allOpen)
            #expect(h.model.split.choice == .allOpen)
            #expect(h.model.splitTokens == [a, b])
            #expect(!h.model.split.renameActive(to: "Nothing active"))
            h.model.split.pick(.saved(saved.id))
            #expect(h.model.splitTokens == [b])

            h.model.split.deleteActive()
            #expect(h.model.workspace.state.layouts.isEmpty)
            #expect(h.model.split.choice == .allOpen)
            #expect(h.model.splitTokens == [a, b])
        }
    }

    @Test("a layout on a group that does not exist is not saved")
    func saveOnUnknownGroup() async throws {
        try await withHarness { h in
            #expect(!h.model.split.save(name: "Ghost", source: .group(GroupID())))
            #expect(h.model.workspace.state.layouts.isEmpty)
            #expect(h.model.split.choice == .allOpen)
        }
    }

    @Test("waiting only keeps the focused pane while it has focus")
    func waitingOnlySticky() async throws {
        try await withHarness { h in
            let a = try await h.newSession("a")
            let b = try await h.newSession("b")
            h.route(a, .userPromptSubmit)
            h.route(a, .permissionRequest(tool: "Bash"))
            h.model.setArrangement(.sideBySide)
            #expect(h.model.split.save(name: "Waiting", source: .waitingOnly))
            h.model.select(a)
            #expect(h.model.splitTokens == [a])
            h.route(a, .stop(lastAssistantMessage: nil))
            #expect(h.model.splitTokens == [a])
            h.model.select(b)
            #expect(h.model.splitTokens.isEmpty)
        }
    }

    @Test("restart restores groups, layouts, arrangement, sort, grouping, both sidebars and the temporary layout")
    func restartRoundTrip() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("stw-store-" + String(UUID().uuidString.prefix(8)))
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = FileWorkspaceStore(directory: directory)
        try await withHarness(store: store) { h in
            let shop = try h.addGroup("Shop")
            h.model.setColor(.palette(.green), of: shop)
            h.model.setArrangement(.sideBySide)
            h.model.setSortMode(.status)
            h.model.setOverviewGrouping(.projects)
            h.model.toggleLeftSidebar()
            h.model.toggleRightSidebar()
            h.model.split.editLayout { $0.columns = 4 }
            h.model.split.editLayout { $0.rows = 2 }
            h.model.split.editLayout { $0.equalWidths = false }
            #expect(h.model.split.save(name: "Review", source: .group(shop)))
            let layoutID = try #require(h.model.workspace.state.activeLayoutID)
            let before = h.model.workspace.state

            let restarted = try await h.restart()
            #expect(restarted.workspace.state == before)
            #expect(restarted.split.choice == .saved(layoutID))
            let layout = restarted.split.layout
            #expect((layout.name, layout.columns, layout.rows, layout.equalWidths) == ("Review", 4, 2, false))
            #expect(layout.source == .group(shop))
            #expect(restarted.workspace.state.leftCollapsed && restarted.workspace.state.rightCollapsed)

            restarted.showSideBySide(.group(shop))
            #expect(restarted.split.choice == .temporary)
            let temporary = try #require(restarted.split.temporaryLayout)
            try await h.savedView()
            let again = try await h.restart()
            #expect(again.split.choice == .temporary)
            #expect(again.split.temporaryLayout == temporary)
            #expect(again.workspace.state.activeLayoutID == layoutID)
        }
    }

    @Test("quit flushes pending workspace changes at once; nothing changed means no write")
    func flushOnQuit() async throws {
        let store = MemoryWorkspaceStore()
        try await withHarness(store: store) { harness in
            harness.model.shutdown()
            #expect(store.saveCount == 0)

            let model = harness.makeModel()
            model.setArrangement(.overview)
            model.toggleRightSidebar()
            #expect(store.saveCount == 0)
            model.shutdown()
            #expect(store.saveCount == 1)
            #expect(store.stored.arrangement == .overview)
            #expect(store.stored.rightCollapsed)
        }
    }
}
