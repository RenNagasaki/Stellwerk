import Foundation
import Testing
@testable import StellwerkCore

private let g1 = WorkspaceFixtures.groupID(1)
private let g2 = WorkspaceFixtures.groupID(2)
private let g3 = WorkspaceFixtures.groupID(3)
private let l1 = WorkspaceFixtures.layoutID(1)
private let l2 = WorkspaceFixtures.layoutID(2)

private func threeGroups() -> WorkspaceState {
    var state = WorkspaceState()
    state.addGroup(named: "Alpha", id: g1)
    state.addGroup(named: "Beta", id: g2)
    state.addGroup(named: "Gamma", id: g3)
    return state
}

private func applied(_ result: Bool) -> Bool { result }

@Suite struct GroupColorTests {
    @Test func paletteValues() {
        #expect(PaletteColor.allCases.map(\.rgb) == [0x7DB3FF, 0xF5A623, 0x6FCF97, 0xFF8A80, 0xB39DFF, 0x9AA3B2])
    }

    @Test func nextUnusedIgnoresCustomColours() {
        let groups = [
            SessionGroup(name: "a", color: .palette(.blue)),
            SessionGroup(name: "b", color: .custom(rgb: 0x123456)),
            SessionGroup(name: "c", color: .custom(rgb: 0x654321)),
        ]
        #expect(GroupColor.nextUnused(in: groups) == .palette(.amber))
    }

    @Test func nextUnusedSkipsUsedColours() {
        let groups = [
            SessionGroup(name: "a", color: .palette(.blue)),
            SessionGroup(name: "b", color: .palette(.green)),
        ]
        #expect(GroupColor.nextUnused(in: groups) == .palette(.amber))
        #expect(GroupColor.nextUnused(in: []) == .palette(.blue))
    }

    @Test func nextUnusedWrapsAfterSixGroups() {
        var groups = PaletteColor.allCases.map { SessionGroup(name: $0.rawValue, color: .palette($0)) }
        #expect(GroupColor.nextUnused(in: groups) == .palette(.blue))
        groups.append(SessionGroup(name: "7", color: .palette(.blue)))
        #expect(GroupColor.nextUnused(in: groups) == .palette(.amber))
    }
}

@Suite struct GroupMutationTests {
    @Test func addGroupTrimsNameAndAssignsNextColour() {
        var state = WorkspaceState()
        let first = state.addGroup(named: "  Backend \n", id: g1)
        let second = state.addGroup(named: "Frontend", id: g2)
        #expect(first == g1)
        #expect(second == g2)
        #expect(state.groups == [
            SessionGroup(id: g1, name: "Backend", color: .palette(.blue)),
            SessionGroup(id: g2, name: "Frontend", color: .palette(.amber)),
        ])
    }

    @Test func addGroupRefusesBlankNameAndDuplicateID() {
        var state = WorkspaceState()
        #expect(state.addGroup(named: "   ", id: g1) == nil)
        state.addGroup(named: "A", id: g1)
        #expect(state.addGroup(named: "B", id: g1) == nil)
        #expect(state.groups.map(\.name) == ["A"])
    }

    @Test func renameTrimsAndRefusesBlank() {
        var state = threeGroups()
        #expect(applied(state.renameGroup(g2, to: "  Infra ")))
        #expect(!applied(state.renameGroup(g2, to: " \t ")))
        #expect(!applied(state.renameGroup(WorkspaceFixtures.groupID(9), to: "X")))
        #expect(state.groups.map(\.name) == ["Alpha", "Infra", "Gamma"])
    }

    @Test func setColor() {
        var state = threeGroups()
        #expect(applied(state.setColor(.palette(.violet), of: g1)))
        #expect(!applied(state.setColor(.palette(.red), of: WorkspaceFixtures.groupID(9))))
        #expect(state.groups.map(\.color) == [.palette(.violet), .palette(.amber), .palette(.green)])
    }

    @Test func setColorStoresAPaletteValueAsItsPaletteEntry() {
        var state = threeGroups()
        #expect(applied(state.setColor(.custom(rgb: 0x7DB3FF), of: g2)))
        #expect(applied(state.setColor(.custom(rgb: 0x12AB34), of: g3)))
        #expect(state.groups.map(\.color) == [.palette(.blue), .palette(.blue), .custom(rgb: 0x12AB34)])
    }

    @Test func moveUpAndDownSwapNeighbours() {
        var state = threeGroups()
        #expect(applied(state.moveGroupUp(g2)))
        #expect(state.groups.map(\.id) == [g2, g1, g3])
        #expect(applied(state.moveGroupDown(g1)))
        #expect(state.groups.map(\.id) == [g2, g3, g1])
    }

    @Test func moveAtTheEdgesIsANoOp() {
        var state = threeGroups()
        #expect(!applied(state.moveGroupUp(g1)))
        #expect(!applied(state.moveGroupDown(g3)))
        #expect(!applied(state.moveGroupUp(WorkspaceFixtures.groupID(9))))
        #expect(state.groups.map(\.id) == [g1, g2, g3])
    }

    @Test func dissolveMovesMembersToUngroupedAndLayoutsToAllOpen() {
        var state = threeGroups()
        state.layouts = [
            SavedLayout(id: l1, name: "Beta only", source: .group(g2)),
            SavedLayout(id: l2, name: "Alpha only", source: .group(g1)),
        ]
        var membership: Membership = ["a": g2, "b": g1, "c": g2]
        #expect(applied(state.dissolveGroup(g2, membership: &membership)))
        #expect(state.groups.map(\.id) == [g1, g3])
        #expect(membership == ["b": g1])
        #expect(state.layouts.map(\.source) == [.allOpen, .group(g1)])
    }

    @Test func dissolveUnknownGroupChangesNothing() {
        var state = threeGroups()
        var membership: Membership = ["a": g1]
        #expect(!applied(state.dissolveGroup(WorkspaceFixtures.groupID(9), membership: &membership)))
        #expect(state.groups.count == 3)
        #expect(membership == ["a": g1])
    }

    @Test func moveSessionBetweenGroupsAndToUngrouped() {
        let state = threeGroups()
        var membership: Membership = [:]
        #expect(state.moveSession("a", to: g1, membership: &membership))
        #expect(state.moveSession("a", to: g3, membership: &membership))
        #expect(membership == ["a": g3])
        #expect(state.moveSession("a", to: nil, membership: &membership))
        #expect(membership == [:])
    }

    @Test func moveSessionToUnknownGroupIsRefused() {
        let state = threeGroups()
        var membership: Membership = ["a": g1]
        #expect(!state.moveSession("a", to: WorkspaceFixtures.groupID(9), membership: &membership))
        #expect(membership == ["a": g1])
    }
}

@Suite struct LayoutMutationTests {
    @Test func saveInsertsThenReplacesByID() {
        var state = WorkspaceState()
        #expect(applied(state.saveLayout(SavedLayout(id: l1, name: " Wide ", columns: 4))))
        #expect(applied(state.saveLayout(SavedLayout(id: l1, name: "Wide", columns: 6, rows: 2))))
        #expect(state.layouts == [SavedLayout(id: l1, name: "Wide", columns: 6, rows: 2)])
    }

    @Test func saveRefusesBlankNameAndUnknownGroup() {
        var state = WorkspaceState()
        #expect(!applied(state.saveLayout(SavedLayout(id: l1, name: "  "))))
        #expect(!applied(state.saveLayout(SavedLayout(id: l1, name: "G", source: .group(g1)))))
        #expect(state.layouts.isEmpty)
    }

    @Test func renameLayout() {
        var state = WorkspaceState(layouts: [SavedLayout(id: l1, name: "Old")])
        #expect(applied(state.renameLayout(l1, to: " New ")))
        #expect(!applied(state.renameLayout(l1, to: "")))
        #expect(!applied(state.renameLayout(l2, to: "X")))
        #expect(state.layouts.map(\.name) == ["New"])
    }

    @Test func deletingTheActiveLayoutClearsIt() {
        var state = WorkspaceState(layouts: [SavedLayout(id: l1, name: "A"), SavedLayout(id: l2, name: "B")])
        #expect(applied(state.selectLayout(l1)))
        #expect(applied(state.deleteLayout(l2)))
        #expect(state.activeLayoutID == l1)
        #expect(applied(state.deleteLayout(l1)))
        #expect(state.activeLayoutID == nil)
        #expect(state.layouts.isEmpty)
        #expect(!applied(state.deleteLayout(l1)))
    }

    @Test func selectUnknownLayoutIsRefused() {
        var state = WorkspaceState(layouts: [SavedLayout(id: l1, name: "A")], activeLayoutID: l1)
        #expect(!applied(state.selectLayout(l2)))
        #expect(state.activeLayoutID == l1)
        #expect(applied(state.selectLayout(nil)))
        #expect(state.activeLayout == nil)
    }
}

@Suite struct SavedLayoutTests {
    @Test func clampsColumnsAndRows() {
        let wide = SavedLayout(name: "w", columns: 20, rows: 0)
        #expect(wide.columns == 12)
        #expect(wide.rows == 1)
        let tall = SavedLayout(name: "t", columns: 0, rows: 9)
        #expect(tall.columns == 1)
        #expect(tall.rows == 3)
    }

    @Test func panesPerPageNeverExceedTwelve() {
        #expect(SavedLayout(name: "a", columns: 12, rows: 3).rows == 1)
        #expect(SavedLayout(name: "b", columns: 5, rows: 3).rows == 2)
        #expect(SavedLayout(name: "c", columns: 4, rows: 3).panesPerPage == 12)
    }

    @Test func clampsAfterChange() {
        var layout = SavedLayout(name: "x", columns: 4, rows: 3)
        layout.columns = 7
        #expect(layout.rows == 1)
        #expect(layout.columns == 7)
        layout.rows = 3
        #expect(layout.rows == 1)
    }
}
