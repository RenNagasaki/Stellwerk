import Foundation
import Testing
@testable import StellwerkCore

private let g1 = WorkspaceFixtures.groupID(1)
private let g2 = WorkspaceFixtures.groupID(2)

private let summaries = [
    WorkspaceFixtures.summary("a", status: .running),
    WorkspaceFixtures.summary("b", status: .waiting(.question)),
    WorkspaceFixtures.summary("c", status: .done),
    WorkspaceFixtures.summary("d", status: .waiting(.permission(tool: nil))),
    WorkspaceFixtures.summary("e", status: .paused),
]
private let membership: Membership = ["a": g1, "c": g1, "d": g2]
private let groups = [SessionGroup(id: g1, name: "One", color: .palette(.blue)), SessionGroup(id: g2, name: "Two", color: .palette(.amber))]

private func resolve(
    _ source: LayoutSource,
    columns: SplitColumns = SplitColumns(),
    sticky: String? = nil
) -> [String] {
    SplitContent.resolve(layout: SavedLayout(name: "x", source: source), summaries: summaries,
                         membership: membership, groups: groups, columns: columns, sticky: sticky)
}

@Suite struct SplitContentTests {
    @Test func allOpenInStartOrder() {
        #expect(resolve(.allOpen) == ["a", "b", "c", "d", "e"])
    }

    @Test func groupSource() {
        #expect(resolve(.group(g1)) == ["a", "c"])
        #expect(resolve(.group(WorkspaceFixtures.groupID(9))) == [])
    }

    @Test func ungroupedSourceShowsOnlySessionsWithoutAGroup() {
        #expect(resolve(.ungrouped) == ["b", "e"])
    }

    @Test func ungroupedSourceSurvivesEncoding() throws {
        let layout = SavedLayout(name: "Loose", source: .ungrouped, columns: 3)
        let decoded = try JSONDecoder().decode(SavedLayout.self, from: JSONEncoder().encode(layout))
        #expect(decoded.source == .ungrouped)
    }

    @Test func waitingOnlyWithStickyFocus() {
        #expect(resolve(.waitingOnly) == ["b", "d"])
        #expect(resolve(.waitingOnly, sticky: "c") == ["b", "c", "d"])
        #expect(resolve(.waitingOnly, sticky: "gone") == ["b", "d"])
    }

    @Test func closedColumnsAreRemoved() {
        var columns = SplitColumns()
        columns.close("b")
        columns.close("e")
        #expect(resolve(.allOpen, columns: columns) == ["a", "c", "d"])
    }

    @Test func addedColumnGoesRightAfterItsAnchor() {
        var columns = SplitColumns()
        columns.add("e", after: "a")
        #expect(resolve(.group(g1), columns: columns) == ["a", "e", "c"])
    }

    @Test func addedColumnAtTheStartAndAfterAMissingAnchor() {
        var columns = SplitColumns()
        columns.add("b", after: nil)
        columns.add("e", after: "zzz")
        #expect(resolve(.group(g1), columns: columns) == ["b", "a", "c", "e"])
    }

    @Test func addedAfterAnAddedColumnChains() {
        var columns = SplitColumns()
        columns.add("b", after: "a")
        columns.add("e", after: "b")
        #expect(resolve(.group(g1), columns: columns) == ["a", "b", "e", "c"])
    }

    @Test func addingAPresentSessionMovesIt() {
        var columns = SplitColumns()
        columns.add("a", after: "d")
        #expect(resolve(.allOpen, columns: columns) == ["b", "c", "d", "a", "e"])
    }

    @Test func addingAClosedSessionReopensItAndClosingAnAddedOneRemovesIt() {
        var columns = SplitColumns()
        columns.close("c")
        columns.add("c", after: "a")
        #expect(columns.closed.isEmpty)
        #expect(resolve(.group(g1), columns: columns) == ["a", "c"])
        columns.add("e", after: "c")
        columns.close("e")
        #expect(columns.added == [AddedColumn(token: "c", after: "a")])
        #expect(resolve(.group(g1), columns: columns) == ["a", "c"])
    }

    @Test func removingAnAnchorKeepsDependentColumnsInPlace() {
        var columns = SplitColumns()
        columns.add("b", after: "a")
        columns.add("e", after: "b")
        columns.remove("b")
        #expect(columns.added == [AddedColumn(token: "e", after: "a")])
        #expect(resolve(.group(g1), columns: columns) == ["a", "e", "c"])
    }

    @Test func closingARulePaneKeepsColumnsAddedAfterItInPlace() {
        var columns = SplitColumns()
        columns.add("e", after: "a")
        columns.close("a")
        #expect(resolve(.group(g1), columns: columns) == ["e", "c"])
        columns.close("c")
        columns.add("b", after: "c")
        #expect(resolve(.group(g1), columns: columns) == ["e", "b"])
    }

    @Test func removingARulePaneReanchorsItsColumnsOnThePaneShownBefore() {
        var columns = SplitColumns()
        columns.add("e", after: "c")
        columns.remove("c", shown: ["a", "c", "e"])
        #expect(columns.added == [AddedColumn(token: "e", after: "a")])
        var first = SplitColumns()
        first.add("e", after: "a")
        first.remove("a", shown: ["a", "e", "c"])
        #expect(first.added == [AddedColumn(token: "e", after: nil)])
    }

    @Test func removingAClosedRulePaneKeepsItsColumnsInPlace() {
        var columns = SplitColumns()
        columns.add("e", after: "c")
        columns.close("c")
        let order = SplitContent.resolve(layout: SavedLayout(name: "x", source: .allOpen), summaries: summaries,
                                         membership: membership, groups: groups, columns: columns, keepClosed: true)
        #expect(order == ["a", "b", "c", "e", "d"])
        columns.remove("c", shown: order)
        #expect(columns.added == [AddedColumn(token: "e", after: "b")])
        let remaining = summaries.filter { $0.token != "c" }
        #expect(SplitContent.resolve(layout: SavedLayout(name: "x", source: .allOpen), summaries: remaining,
                                     membership: membership, groups: groups, columns: columns) == ["a", "b", "e", "d"])
    }

    @Test func addedSessionThatNoLongerExistsIsSkipped() {
        var columns = SplitColumns()
        columns.add("ghost", after: "a")
        #expect(resolve(.group(g1), columns: columns) == ["a", "c"])
    }

    @Test func pagesHoldColumnsTimesRows() {
        let tokens = (1...7).map { "s\($0)" }
        #expect(SplitContent.pages(tokens, columns: 3, rows: 1) == [["s1", "s2", "s3"], ["s4", "s5", "s6"], ["s7"]])
        #expect(SplitContent.pages(tokens, columns: 4, rows: 2) == [tokens])
        #expect(SplitContent.pages([], columns: 4, rows: 2) == [])
    }

    @Test func pagesNeverExceedTwelvePanes() {
        let tokens = (1...30).map { "s\($0)" }
        let pages = SplitContent.pages(tokens, columns: 12, rows: 3)
        #expect(pages.map(\.count) == [12, 12, 6])
        #expect(SplitContent.pages(tokens, columns: 0, rows: 0).count == 30)
    }

    @Test func pageIndexOfAToken() {
        let tokens = (1...13).map { "s\($0)" }
        #expect(SplitContent.pageIndex(of: "s13", in: tokens, columns: 6, rows: 2) == 1)
        #expect(SplitContent.pageIndex(of: "s12", in: tokens, columns: 6, rows: 2) == 0)
        #expect(SplitContent.pageIndex(of: "x", in: tokens, columns: 6, rows: 2) == nil)
    }
}

@Suite struct WorkspaceSelectionTests {
    @Test func afterCloseSelectsNextElsePreviousElseNone() {
        #expect(WorkspaceSelection.afterClose(selected: "b", order: ["a", "b", "c"]) == "c")
        #expect(WorkspaceSelection.afterClose(selected: "c", order: ["a", "b", "c"]) == "b")
        #expect(WorkspaceSelection.afterClose(selected: "a", order: ["a"]) == nil)
        #expect(WorkspaceSelection.afterClose(selected: "x", order: ["a", "b"]) == "a")
        #expect(WorkspaceSelection.afterClose(selected: "x", order: []) == nil)
    }

    @Test func nextAndPreviousWrap() {
        let order = ["a", "b", "c"]
        #expect(WorkspaceSelection.next(from: "a", in: order) == "b")
        #expect(WorkspaceSelection.next(from: "c", in: order) == "a")
        #expect(WorkspaceSelection.previous(from: "b", in: order) == "a")
        #expect(WorkspaceSelection.previous(from: "a", in: order) == "c")
        #expect(WorkspaceSelection.next(from: "a", in: ["a"]) == "a")
    }

    @Test func nextAndPreviousFromOutsideTheOrder() {
        #expect(WorkspaceSelection.next(from: nil, in: ["a", "b"]) == "a")
        #expect(WorkspaceSelection.next(from: "hidden", in: ["a", "b"]) == "a")
        #expect(WorkspaceSelection.previous(from: nil, in: ["a", "b"]) == "b")
        #expect(WorkspaceSelection.next(from: "a", in: []) == nil)
        #expect(WorkspaceSelection.previous(from: "a", in: []) == nil)
    }

    @Test func newSessionJoinsTheSelectedSessionsGroup() {
        #expect(WorkspaceSelection.groupForNewSession(selected: "a", membership: membership) == g1)
        #expect(WorkspaceSelection.groupForNewSession(selected: "b", membership: membership) == nil)
        #expect(WorkspaceSelection.groupForNewSession(selected: nil, membership: membership) == nil)
    }

    @Test func removeSessionPurgesEveryTrace() {
        var members: Membership = ["a": g1, "c": g1]
        var userNames = ["a": "Mine", "c": "Other"]
        var columns = SplitColumns()
        columns.add("a", after: nil)
        columns.add("e", after: "a")
        columns.close("b")
        var sticky: String? = "a"
        WorkspaceSelection.removeSession("a", membership: &members, userNames: &userNames,
                                         columns: &columns, sticky: &sticky)
        #expect(members == ["c": g1])
        #expect(userNames == ["c": "Other"])
        #expect(columns.added == [AddedColumn(token: "e", after: nil)])
        #expect(columns.closed == ["b"])
        #expect(sticky == nil)

        WorkspaceSelection.removeSession("b", membership: &members, userNames: &userNames,
                                         columns: &columns, sticky: &sticky)
        #expect(columns.closed.isEmpty)
    }

    @Test func removeSessionKeepsAnotherSticky() {
        var members: Membership = [:]
        var userNames: [String: String] = [:]
        var columns = SplitColumns()
        var sticky: String? = "c"
        WorkspaceSelection.removeSession("a", membership: &members, userNames: &userNames,
                                         columns: &columns, sticky: &sticky)
        #expect(sticky == "c")
    }
}
