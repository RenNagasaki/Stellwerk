import Foundation
@testable import Stellwerk
import StellwerkCore
import Testing

@Suite("Groups, sidebar sort and search")
@MainActor
struct GroupAndSidebarTests {
    // MARK: Groups

    @Test("New group gets the default name and the next unused colour")
    func addGroup() async throws {
        try await withHarness { h in
            let first = try #require(h.model.addGroup())
            let second = try #require(h.model.addGroup())
            let groups = h.model.workspace.state.groups
            #expect(groups.map(\.id) == [first, second])
            #expect(groups.map(\.name) == [L10n.string("group.defaultName"), L10n.format("group.defaultNameNumbered", 2)])
            #expect(groups.map(\.color) == [.palette(.blue), .palette(.amber)])
        }
    }

    @Test("rename and colour change the group")
    func renameAndColour() async throws {
        try await withHarness { h in
            let id = try h.addGroup("Shop")
            h.model.setColor(.palette(.violet), of: id)
            #expect(h.model.rename(.group(id), to: " Tooling "))
            #expect(h.model.workspace.state.groups == [SessionGroup(id: id, name: "Tooling", color: .palette(.violet))])
        }
    }

    @Test("move up and down reorder the groups and stop at the edges")
    func reorder() async throws {
        try await withHarness { h in
            let a = try h.addGroup("A")
            let b = try h.addGroup("B")
            let c = try h.addGroup("C")
            h.model.moveGroupUp(a)
            h.model.moveGroupDown(c)
            #expect(h.model.workspace.state.groups.map(\.id) == [a, b, c])
            h.model.moveGroupDown(a)
            #expect(h.model.workspace.state.groups.map(\.id) == [b, a, c])
            h.model.moveGroupUp(c)
            #expect(h.model.workspace.state.groups.map(\.id) == [b, c, a])
        }
    }

    @Test("dissolve moves the members to Ungrouped and turns layouts on the group into all open")
    func dissolve() async throws {
        try await withHarness { h in
            let shop = try h.addGroup("Shop")
            let tools = try h.addGroup("Tools")
            let a = try await h.newSession("a")
            let b = try await h.newSession("b")
            h.model.moveSession(a, to: .group(shop))
            h.model.moveSession(b, to: .group(tools))
            #expect(h.model.split.save(name: "Shop view", source: .group(shop)))
            let layoutID = try #require(h.model.workspace.state.activeLayoutID)
            h.model.showSideBySide(.group(shop))

            h.model.dissolveGroup(shop)
            #expect(h.model.workspace.state.groups.map(\.id) == [tools])
            #expect(h.model.membership == [b: tools])
            #expect(h.model.groupID(of: a) == nil)
            #expect(h.model.split.temporaryLayout?.source == .allOpen)
            #expect(h.model.workspace.state.layouts.first { $0.id == layoutID }?.source == .allOpen)
            #expect(h.model.splitTokens == [a, b])
        }
    }

    @Test("dissolving an unknown group changes nothing")
    func dissolveUnknown() async throws {
        try await withHarness { h in
            let shop = try h.addGroup("Shop")
            let a = try await h.newSession("a")
            h.model.moveSession(a, to: .group(shop))
            h.model.dissolveGroup(GroupID())
            #expect(h.model.membership == [a: shop])
            #expect(h.model.workspace.state.groups.count == 1)
        }
    }

    @Test("move to a group and back to Ungrouped, the path a drop takes; unknown targets are refused")
    func moveSession() async throws {
        try await withHarness { h in
            let shop = try h.addGroup("Shop")
            let a = try await h.newSession("a")
            h.model.moveSession(a, to: .group(shop))
            #expect(h.model.groupID(of: a) == shop)
            #expect(h.model.sessions(in: .group(shop)).map(\.token) == [a])
            h.model.moveSession(a, to: .group(GroupID()))
            #expect(h.model.groupID(of: a) == shop)
            h.model.moveSession("missing", to: .group(shop))
            #expect(h.model.membership == [a: shop])
            h.model.moveSession(a, to: .ungrouped)
            #expect(h.model.groupID(of: a) == nil)
            #expect(h.model.sessions(in: .ungrouped).map(\.token) == [a])
        }
    }

    // MARK: Sort

    @Test("Groups: user groups in order, empty ones too, Ungrouped last")
    func sortByGroups() async throws {
        try await withHarness { h in
            let shop = try h.addGroup("Shop")
            let empty = try h.addGroup("Empty")
            let a = try await h.newSession("a")
            let b = try await h.newSession("b")
            let c = try await h.newSession("c")
            h.model.moveSession(c, to: .group(shop))
            h.model.setSortMode(.groups)
            #expect(h.model.sections.map(\.key) == [.group(shop), .group(empty), .ungrouped])
            #expect(h.model.sections.map { $0.sessions.map(\.token) } == [[c], [], [a, b]])
        }
    }

    @Test("Projects: one section per folder, sorted by label")
    func sortByProjects() async throws {
        try await withHarness { h in
            let web = try await h.newSession("web")
            let api = try await h.newSession("api")
            let web2 = try await h.newSession("web")
            h.model.setSortMode(.projects)
            #expect(h.model.workspace.state.sortMode == .projects)
            #expect(h.model.sections.map { $0.sessions.map(\.token) } == [[api], [web, web2]])
            #expect(h.model.visibleOrder == [api, web, web2])
        }
    }

    @Test("Status: waiting first, then running, then done, with counts")
    func sortByStatus() async throws {
        try await withHarness { h in
            let done = try await h.newSession("a")
            let running = try await h.newSession("b")
            let waiting = try await h.newSession("c")
            h.route(running, .userPromptSubmit)
            h.route(waiting, .userPromptSubmit)
            h.route(waiting, .permissionRequest(tool: "Bash"))
            h.model.setSortMode(.status)
            #expect(h.model.sections.map(\.key) == [.status(.waiting), .status(.running), .status(.done)])
            #expect(h.model.visibleOrder == [waiting, running, done])
            #expect(h.model.sections.map(\.counts) == [
                StatusCounts([.waiting(.permission(tool: "Bash"))]), StatusCounts([.running]), StatusCounts([.done]),
            ])
        }
    }

    // MARK: Search

    @Test("search matches name, project and group, ignoring case and diacritics")
    func search() async throws {
        try await withHarness { h in
            let zurich = try h.addGroup("Zürich")
            let named = try await h.newSession("one")
            let project = try await h.newSession("checkout-service")
            let grouped = try await h.newSession("three")
            let other = try await h.newSession("four")
            #expect(h.model.rename(.session(named), to: "Checkout fix"))
            h.model.moveSession(grouped, to: .group(zurich))

            h.model.searchQuery = "CHECKOUT"
            #expect(Set(h.model.visibleOrder) == [named, project])
            h.model.searchQuery = "zurich"
            #expect(h.model.visibleOrder == [grouped])
            #expect(h.model.sections.map(\.key) == [.group(zurich)])
            h.model.searchQuery = "  "
            #expect(h.model.visibleOrder.count == 4)
            #expect(h.model.visibleOrder.contains(other))
        }
    }

    @Test("search without hits leaves no section, so the sidebar shows its no-match hint")
    func searchNoHits() async throws {
        try await withHarness { h in
            _ = try h.addGroup("Shop")
            _ = try await h.newSession("a")
            h.model.searchQuery = "nothing like this"
            #expect(h.model.sections.isEmpty)
            #expect(h.model.visibleOrder.isEmpty)
            h.model.selectNext()
            #expect(h.model.selectedToken == h.model.sessions.first?.token)
        }
    }

    // MARK: Sidebars

    @Test("both sidebars toggle; Cmd+K opens a collapsed sidebar and asks for the search focus")
    func sidebars() async throws {
        try await withHarness { h in
            h.model.toggleLeftSidebar()
            h.model.toggleRightSidebar()
            #expect(h.model.workspace.state.leftCollapsed)
            #expect(h.model.workspace.state.rightCollapsed)
            h.model.focusSearch()
            #expect(!h.model.workspace.state.leftCollapsed)
            #expect(h.model.workspace.state.rightCollapsed)
            #expect(h.model.searchFocusRequested)
            h.model.toggleRightSidebar()
            #expect(!h.model.workspace.state.rightCollapsed)
        }
    }
}
