import Foundation
@testable import Stellwerk
import StellwerkCore
import Testing

@Suite("Overview, group panel and context menus")
@MainActor
struct OverviewAndMenuTests {
    @Test("overview sections follow the overview grouping, not the sidebar sort")
    func overviewGrouping() async throws {
        try await withHarness { h in
            let shop = try h.addGroup("Shop")
            let a = try await h.newSession("web")
            let b = try await h.newSession("api")
            h.model.moveSession(a, to: .group(shop))
            h.route(b, .userPromptSubmit)
            h.model.setSortMode(.status)

            #expect(OverviewContent(model: h.model).sections.map(\.key) == [.group(shop), .ungrouped])
            h.model.setOverviewGrouping(.projects)
            #expect(OverviewContent(model: h.model).sections.map { $0.sessions.map(\.token) } == [[b], [a]])
            h.model.setOverviewGrouping(.status)
            #expect(OverviewContent(model: h.model).sections.map(\.key) == [.status(.running), .status(.done)])
            #expect(h.model.sections.map(\.key) == [.status(.running), .status(.done)])
        }
    }

    @Test("only waiting keeps waiting sessions and their sections; the totals still count every session")
    func onlyWaiting() async throws {
        try await withHarness { h in
            let shop = try h.addGroup("Shop")
            _ = try h.addGroup("Empty")
            let a = try await h.newSession("a")
            let b = try await h.newSession("b")
            let c = try await h.newSession("c")
            h.model.moveSession(a, to: .group(shop))
            h.route(b, .userPromptSubmit)
            h.route(b, .preToolUse(tool: "AskUserQuestion"), toolUseID: "toolu_1")
            h.route(c, .userPromptSubmit)

            h.model.overviewOnlyWaiting = true
            let content = OverviewContent(model: h.model)
            #expect(content.sections.map(\.key) == [.ungrouped])
            #expect(content.sections.map { $0.sessions.map(\.token) } == [[b]])
            #expect(content.summaries.map(\.token) == [a, b, c])
            #expect(StatusCounts(summaries: content.summaries) == StatusCounts([.done, .waiting(.question), .running]))

            h.route(b, .postToolUse(tool: "AskUserQuestion"), toolUseID: "toolu_1")
            #expect(OverviewContent(model: h.model).sections.isEmpty)
            h.model.overviewOnlyWaiting = false
            #expect(OverviewContent(model: h.model).sections.count == 3)
        }
    }

    @Test("an overview card opens its session in Tabs")
    func openFromOverview() async throws {
        try await withHarness { h in
            let a = try await h.newSession("a")
            _ = try await h.newSession("b")
            h.model.setArrangement(.overview)
            h.model.open(a)
            #expect(h.model.selectedToken == a)
            #expect(h.model.workspace.state.arrangement == .tabs)
        }
    }

    @Test("group panel: the selected session's group with its counts, nothing without a selection")
    func groupPanel() async throws {
        try await withHarness { h in
            #expect(GroupContext(model: h.model) == nil)
            let shop = try h.addGroup("Shop")
            let a = try await h.newSession("a")
            let b = try await h.newSession("b")
            _ = try await h.newSession("c")
            h.model.moveSession(a, to: .group(shop))
            h.model.moveSession(b, to: .group(shop))
            h.route(b, .userPromptSubmit)
            h.model.select(b)
            let context = try #require(GroupContext(model: h.model))
            #expect(context.bucket == .group(shop))
            #expect(context.counts == StatusCounts([.done, .running]))
            #expect(context.liveTokens.isEmpty)
            h.model.select(h.model.sessions[2].token)
            #expect(GroupContext(model: h.model)?.bucket == .ungrouped)
            #expect(GroupContext(model: h.model)?.counts == StatusCounts([.done]))
        }
    }

    // MARK: Menus

    @Test("session menu: rename, move to group (groups, then Ungrouped), open beside, changes and worktree off outside git, restart, stop, close")
    func sessionMenu() async throws {
        try await withHarness { h in
            let shop = try h.addGroup("Shop")
            let tools = try h.addGroup("Tools")
            let a = try await h.newSession("a")
            h.model.moveSession(a, to: .group(tools))
            #expect(ContextMenuItem.session(a, in: h.model) == [
                .rename,
                .moveToGroup(choices: [.group(shop), .group(tools), .ungrouped], current: .group(tools)),
                .openBeside,
                .viewChanges(enabled: false),
                .moveToWorktree(.unavailable),
                .divider,
                .lifecycle(.restart),
                .stop(enabled: false),
                .close,
            ])
        }
    }

    @Test("group menu: move up off for the first group, move down off for the last, stop all off without live sessions")
    func groupMenu() async throws {
        try await withHarness { h in
            let first = try h.addGroup("First")
            let last = try h.addGroup("Last")
            h.model.setColor(.palette(.red), of: last)
            let state = h.model.workspace.state
            #expect(ContextMenuItem.group(try #require(state.group(first)), in: h.model) == [
                .rename, .colour(current: .palette(.blue)), .customColour, .moveUp(enabled: false), .moveDown(enabled: true),
                .divider,
                .allSideBySide, .pauseAll(enabled: false), .resumeAll(enabled: false), .stopAll(enabled: false),
                .divider, .dissolve,
            ])
            #expect(ContextMenuItem.group(try #require(state.group(last)), in: h.model) == [
                .rename, .colour(current: .palette(.red)), .customColour, .moveUp(enabled: true), .moveDown(enabled: false),
                .divider,
                .allSideBySide, .pauseAll(enabled: false), .resumeAll(enabled: false), .stopAll(enabled: false),
                .divider, .dissolve,
            ])
        }
    }

    @Test("the only group can move neither up nor down")
    func singleGroupMenu() async throws {
        try await withHarness { h in
            let only = try h.addGroup("Only")
            let items = ContextMenuItem.group(try #require(h.model.workspace.state.group(only)), in: h.model)
            #expect(items.contains(.moveUp(enabled: false)))
            #expect(items.contains(.moveDown(enabled: false)))
        }
    }

    @Test("Ungrouped menu: only All side by side, Pause all, Resume all and Stop all")
    func ungroupedMenu() async throws {
        try await withHarness { h in
            _ = try await h.newSession("a")
            #expect(ContextMenuItem.bucket(.ungrouped, in: h.model) == [
                .allSideBySide, .pauseAll(enabled: false), .resumeAll(enabled: false), .stopAll(enabled: false),
            ])
        }
    }

    @Test("live sessions enable Stop and Stop all in the menus")
    func menusWithLiveSessions() async throws {
        try await withHarness(live: true) { h in
            let shop = try h.addGroup("Shop")
            let a = try await h.newSession("a")
            h.model.moveSession(a, to: .group(shop))
            _ = try await h.waitStarted("a")
            #expect(ContextMenuItem.session(a, in: h.model).contains(.stop(enabled: true)))
            #expect(ContextMenuItem.session(a, in: h.model).contains(.lifecycle(.pause(enabled: true))))
            let group = try #require(h.model.workspace.state.group(shop))
            #expect(ContextMenuItem.group(group, in: h.model).contains(.stopAll(enabled: true)))
            #expect(ContextMenuItem.group(group, in: h.model).contains(.pauseAll(enabled: true)))
            #expect(ContextMenuItem.bucket(.ungrouped, in: h.model) == [
                .allSideBySide, .pauseAll(enabled: false), .resumeAll(enabled: false), .stopAll(enabled: false),
            ])
        }
    }
}
