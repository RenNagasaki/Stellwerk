import Foundation
@testable import Stellwerk
import StellwerkCore
import Testing

@Suite("Sessions: start, names, selection")
@MainActor
struct SessionTests {
    @Test("no new session before the login environment is loaded")
    func newSessionWaitsForEnvironment() async throws {
        let harness = try AppHarness()
        #expect(!harness.model.canStartSession)
        #expect(!harness.model.canOpenStartCommands)
        harness.model.openNewProject()
        harness.model.openIndependent()
        #expect(harness.model.sheet == nil)
        #expect(harness.model.newProject == nil)
        #expect(harness.model.startProject(at: try harness.folder("alpha")) == nil)
        #expect(harness.model.sessions.isEmpty)
        await harness.tearDown()
    }

    @Test("a cancelled Other folder panel in the new project sheet changes nothing and keeps the sheet")
    func cancelledPanel() async throws {
        try await withHarness { h in
            h.model.openNewProject()
            #expect(h.model.sheet == .newProject)
            let sheet = try #require(h.model.newProject)
            let before = sheet.currentFolder
            await sheet.chooseOtherFolder()
            #expect(h.picker.purposes == [.project])
            #expect(!h.model.isPickingFolder)
            #expect(h.model.sessions.isEmpty)
            #expect(h.model.sheet == .newProject)
            #expect(sheet.currentFolder == before)
            #expect(sheet.selection == nil)
            #expect(h.model.canStartSession)
        }
    }

    @Test("the Other folder panel cannot open twice at once; the chosen folder becomes current and selected")
    func panelOpensOnce() async throws {
        try await withHarness { h in
            h.picker.queue = [try h.folder("alpha"), try h.folder("beta")]
            h.picker.holds = true
            h.model.openNewProject()
            let sheet = try #require(h.model.newProject)
            let first = Task { await sheet.chooseOtherFolder() }
            try await waitUntil("panel open") { h.model.isPickingFolder }
            #expect(!h.model.canStartSession)
            #expect(!sheet.canStart)
            await sheet.chooseOtherFolder()
            #expect(h.picker.requests == 1)
            h.picker.release()
            await first.value

            let alpha = ProjectPath.standardize(try h.folder("alpha").path)
            #expect(sheet.currentFolder == alpha)
            #expect(sheet.selection == alpha)
            #expect(h.model.sessions.isEmpty)
            #expect(h.model.sheet == .newProject)
        }
    }

    @Test("a session without claude on the PATH shows the launch problem and is not live")
    func claudeMissing() async throws {
        try await withHarness { h in
            let token = try await h.newSession("alpha")
            let session = try #require(h.model.session(token))
            #expect(session.launchProblem == .claudeNotFound)
            #expect(session.terminalView == nil)
            #expect(!h.model.isLive(token))
            #expect(h.model.liveCount == 0)
        }
    }

    // MARK: Names

    @Test("name: folder, then Claude's title, then the user's name")
    func nameRule() async throws {
        try await withHarness { h in
            let token = try await h.newSession("shop-api")
            let session = try #require(h.model.session(token))
            #expect(h.model.displayName(of: session) == "shop-api")

            h.setTitle(token, "Claude Code")
            #expect(h.model.displayName(of: session) == "shop-api")
            h.setTitle(token, "\u{25D0} Fix the login bug")
            #expect(h.model.displayName(of: session) == "Fix the login bug")
            h.setTitle(token, "\u{2733} Fix the login bug")
            h.setTitle(token, "")
            #expect(h.model.displayName(of: session) == "Fix the login bug")

            h.model.requestRename(.session(token))
            #expect(h.model.renameTarget == .session(token))
            #expect(h.model.currentName(of: .session(token)) == "Fix the login bug")
            #expect(h.model.rename(.session(token), to: "  Login  "))
            #expect(h.model.renameTarget == nil)
            #expect(h.model.displayName(of: session) == "Login")
            h.setTitle(token, "\u{2733} Another task")
            #expect(h.model.displayName(of: session) == "Login")
            #expect(h.model.summaries.first?.name == "Login")
        }
    }

    @Test("a blank session name goes back to Claude's title, or to the folder without one")
    func blankRenameResets() async throws {
        try await withHarness { h in
            let titled = try await h.newSession("alpha")
            let plain = try await h.newSession("beta")
            h.setTitle(titled, "\u{2733} Write docs")
            for token in [titled, plain] {
                #expect(h.model.rename(.session(token), to: "Mine"))
                #expect(h.model.rename(.session(token), to: "   "))
            }
            #expect(h.model.sessions.map { h.model.displayName(of: $0) } == ["Write docs", "beta"])
            #expect(h.model.userNames.isEmpty)
        }
    }

    @Test("renaming to the shown title does not pin it")
    func renameToShownTitle() async throws {
        try await withHarness { h in
            let token = try await h.newSession("alpha")
            h.setTitle(token, "\u{2733} First task")
            #expect(h.model.rename(.session(token), to: "First task"))
            h.setTitle(token, "\u{2733} Second task")
            #expect(h.model.summaries.first?.name == "Second task")
        }
    }

    @Test("rename of an unknown session or a blank group name is refused and keeps the sheet")
    func refusedRenames() async throws {
        try await withHarness { h in
            let group = try h.addGroup("Shop")
            h.model.requestRename(.group(group))
            #expect(!h.model.rename(.group(group), to: "  "))
            #expect(h.model.renameTarget == .group(group))
            #expect(h.model.workspace.state.group(group)?.name == "Shop")
            #expect(!h.model.rename(.session("missing"), to: "X"))
            #expect(h.model.currentName(of: .session("missing")) == "")
            h.model.cancelRename()
            #expect(h.model.renameTarget == nil)
        }
    }

    // MARK: New session per arrangement

    @Test("Tabs: the new session is selected and Tabs stay")
    func newSessionInTabs() async throws {
        try await withHarness { h in
            let first = try await h.newSession("alpha")
            #expect(h.model.selectedToken == first)
            let second = try await h.newSession("beta")
            #expect(h.model.selectedToken == second)
            #expect(h.model.workspace.state.arrangement == .tabs)
        }
    }

    @Test("Overview: the new session is selected and the app switches to Tabs")
    func newSessionInOverview() async throws {
        try await withHarness { h in
            h.model.setArrangement(.overview)
            let token = try await h.newSession("alpha")
            #expect(h.model.selectedToken == token)
            #expect(h.model.workspace.state.arrangement == .tabs)
        }
    }

    @Test("Side by side: the new session goes right after the focused pane and its page is shown")
    func newSessionInSideBySide() async throws {
        try await withHarness { h in
            let a = try await h.newSession("a")
            let b = try await h.newSession("b")
            let c = try await h.newSession("c")
            h.model.setArrangement(.sideBySide)
            h.model.split.editLayout { $0.columns = 1 }
            h.model.select(a)
            let d = try await h.newSession("d")
            #expect(h.model.splitTokens == [a, d, b, c])
            #expect(h.model.selectedToken == d)
            #expect(h.model.splitPageIndex == 1)
            #expect(h.model.workspace.state.arrangement == .sideBySide)
        }
    }

    @Test("a new session joins the selected session's group, else Ungrouped")
    func groupOfNewSession() async throws {
        try await withHarness { h in
            let shop = try h.addGroup("Shop")
            let a = try await h.newSession("a")
            h.model.moveSession(a, to: .group(shop))
            let b = try await h.newSession("b")
            #expect(h.model.groupID(of: b) == shop)
            h.model.moveSession(b, to: .ungrouped)
            let c = try await h.newSession("c")
            #expect(h.model.groupID(of: c) == nil)
        }
    }

    // MARK: Switching

    @Test("next and previous follow the sidebar order and wrap")
    func switchingWraps() async throws {
        try await withHarness { h in
            let shop = try h.addGroup("Shop")
            let a = try await h.newSession("a")
            let b = try await h.newSession("b")
            let c = try await h.newSession("c")
            h.model.moveSession(c, to: .group(shop))
            #expect(h.model.visibleOrder == [c, a, b])

            h.model.select(b)
            h.model.selectNext()
            #expect(h.model.selectedToken == c)
            h.model.selectNext()
            #expect(h.model.selectedToken == a)
            h.model.selectPrevious()
            #expect(h.model.selectedToken == c)
            h.model.selectPrevious()
            #expect(h.model.selectedToken == b)
        }
    }

    @Test("while searching, switching only visits the hits")
    func switchingWhileSearching() async throws {
        try await withHarness { h in
            let a = try await h.newSession("api-one")
            _ = try await h.newSession("web")
            let c = try await h.newSession("api-two")
            h.model.searchQuery = "api"
            #expect(h.model.visibleOrder == [a, c])
            h.model.select(c)
            h.model.selectNext()
            #expect(h.model.selectedToken == a)
            h.model.selectNext()
            #expect(h.model.selectedToken == c)
        }
    }

    @Test("switching with no session does nothing; select of an unknown token is ignored")
    func switchingEdges() async throws {
        try await withHarness { h in
            h.model.selectNext()
            h.model.selectPrevious()
            #expect(h.model.selectedToken == nil)
            let a = try await h.newSession("a")
            h.model.select("missing")
            #expect(h.model.selectedToken == a)
            h.model.selectNext()
            #expect(h.model.selectedToken == a)
        }
    }

    // MARK: Close

    @Test("close selects the next session, the last one selects the previous, the only one selects none")
    func selectionAfterClose() async throws {
        try await withHarness { h in
            let a = try await h.newSession("a")
            let b = try await h.newSession("b")
            let c = try await h.newSession("c")
            h.model.select(b)
            h.model.requestClose(b)
            #expect(h.model.confirmation == nil)
            #expect(h.model.sessions.map(\.token) == [a, c])
            #expect(h.model.selectedToken == c)
            h.model.requestClose(c)
            #expect(h.model.selectedToken == a)
            h.model.requestClose(a)
            #expect(h.model.selectedToken == nil)
            #expect(h.model.sessions.isEmpty)
        }
    }

    @Test("closing a session that is not selected keeps the selection")
    func closeOther() async throws {
        try await withHarness { h in
            let a = try await h.newSession("a")
            let b = try await h.newSession("b")
            h.model.select(a)
            h.model.close(b)
            #expect(h.model.selectedToken == a)
        }
    }

    @Test("close purges group membership, user name and side-by-side columns")
    func closePurges() async throws {
        try await withHarness { h in
            let shop = try h.addGroup("Shop")
            let a = try await h.newSession("a")
            let b = try await h.newSession("b")
            h.model.moveSession(b, to: .group(shop))
            #expect(h.model.rename(.session(b), to: "Named"))
            h.model.openAsColumnBeside(b)
            h.model.close(b)
            #expect(h.model.membership.isEmpty)
            #expect(h.model.userNames.isEmpty)
            #expect(h.model.split.columns == SplitColumns())
            #expect(h.model.split.stickyToken == nil)
            #expect(h.model.splitTokens == [a])
            #expect(h.model.session(b) == nil)
        }
    }
}
