import Foundation
import Testing
@testable import StellwerkCore

private let g1 = WorkspaceFixtures.groupID(1)
private let g2 = WorkspaceFixtures.groupID(2)
private let t0 = WorkspaceFixtures.start

private func at(_ seconds: Double) -> Date { t0.addingTimeInterval(seconds) }

@Suite struct KnownProjectTests {
    @Test func recordAddsWithUnsetChoiceAndStandardizedPath() {
        var state = WorkspaceState()
        let recorded = state.recordProjectUse(path: "/work/./shop/api/", group: nil, at: at(1))
        #expect(recorded)
        #expect(state.knownProjects == [KnownProject(path: "/work/shop/api", group: .unset, lastUsed: at(1))])
    }

    @Test func recordUpdatesLastUseAndChoiceOfTheSameFolder() {
        var state = WorkspaceState()
        state.recordProjectUse(path: "/work/api", group: .group(g1), at: at(1))
        state.recordProjectUse(path: "/work/api/", group: ProjectGroupChoice.noGroup, at: at(5))
        #expect(state.knownProjects == [KnownProject(path: "/work/api", group: .noGroup, lastUsed: at(5))])
    }

    @Test func recordWithNilGroupKeepsTheStoredChoice() {
        var state = WorkspaceState()
        state.recordProjectUse(path: "/work/api", group: .group(g1), at: at(1))
        state.recordProjectUse(path: "/work/api", group: nil, at: at(9))
        #expect(state.knownProjects == [KnownProject(path: "/work/api", group: .group(g1), lastUsed: at(9))])
    }

    @Test func symlinkedFolderCountsOnce() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("stellwerk-kp-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: base) }
        let target = base.appendingPathComponent("target")
        let link = base.appendingPathComponent("link")
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)

        var state = WorkspaceState()
        state.recordProjectUse(path: target.path, group: ProjectGroupChoice.noGroup, at: at(1))
        state.recordProjectUse(path: link.path + "/", group: nil, at: at(2))
        #expect(state.knownProjects.count == 1)
        #expect(state.knownProjects[0].path == ProjectPath.standardize(target.path))
        #expect(state.knownProjects[0].group == .noGroup)
        #expect(state.knownProjects[0].lastUsed == at(2))
        #expect(state.knownProject(at: link.path)?.lastUsed == at(2))
    }

    @Test func blankPathIsRefused() {
        var state = WorkspaceState()
        let recorded = state.recordProjectUse(path: "  ", group: ProjectGroupChoice.noGroup, at: at(1))
        #expect(!recorded)
        #expect(state.knownProjects.isEmpty)
    }

    @Test func recencyOrderWithTiesInStoredOrder() {
        var state = WorkspaceState()
        state.recordProjectUse(path: "/work/a", group: nil, at: at(3))
        state.recordProjectUse(path: "/work/b", group: nil, at: at(7))
        state.recordProjectUse(path: "/work/c", group: nil, at: at(3))
        state.recordProjectUse(path: "/work/d", group: nil, at: at(5))
        #expect(state.knownProjectsByRecency.map(\.path) == ["/work/b", "/work/d", "/work/a", "/work/c"])
    }

    @Test func keepsAtMostFiftyDroppingTheLeastRecentlyUsed() {
        var state = WorkspaceState()
        for n in 0..<50 {
            state.recordProjectUse(path: "/work/p\(n)", group: nil, at: at(Double(100 + n)))
        }
        state.recordProjectUse(path: "/work/p0", group: nil, at: at(1000))
        state.recordProjectUse(path: "/work/new", group: nil, at: at(1001))
        #expect(state.knownProjects.count == 50)
        #expect(state.knownProject(at: "/work/p1") == nil)
        #expect(state.knownProject(at: "/work/p0")?.lastUsed == at(1000))
        #expect(state.knownProject(at: "/work/new")?.lastUsed == at(1001))
        #expect(state.knownProjectsByRecency.last?.path == "/work/p2")
    }

    @Test func removeForgetsOnlyThatProject() {
        var state = WorkspaceState()
        state.recordProjectUse(path: "/work/a", group: nil, at: at(1))
        state.recordProjectUse(path: "/work/b", group: nil, at: at(2))
        let removed = state.removeKnownProject(path: "/work/a/")
        let removedUnknown = state.removeKnownProject(path: "/work/zzz")
        #expect(removed)
        #expect(!removedUnknown)
        #expect(state.knownProjects.map(\.path) == ["/work/b"])
    }

    @Test func dissolveSetsTheChoiceOfItsProjectsToNone() {
        var state = WorkspaceState()
        state.addGroup(named: "One", id: g1)
        state.addGroup(named: "Two", id: g2)
        state.recordProjectUse(path: "/work/a", group: .group(g1), at: at(1))
        state.recordProjectUse(path: "/work/b", group: .group(g2), at: at(2))
        state.recordProjectUse(path: "/work/c", group: .unset, at: at(3))
        var membership: Membership = [:]
        #expect(state.dissolveGroup(g1, membership: &membership))
        #expect(state.knownProjects.map(\.group) == [.noGroup, .group(g2), .unset])
    }

    @Test func folderGroupCannotBeDissolved() {
        var state = WorkspaceState(groups: [
            SessionGroup(id: g1, name: "shop", color: .palette(.blue), origin: .folder(path: "/work/shop", repoCount: 2,
                                                                             customName: false)),
        ])
        state.recordProjectUse(path: "/work/shop/api", group: .group(g1), at: at(1))
        var membership: Membership = ["t": g1]
        #expect(!state.dissolveGroup(g1, membership: &membership))
        #expect(state.groups.map(\.id) == [g1])
        #expect(membership == ["t": g1])
        #expect(state.knownProjects[0].group == .group(g1))
    }

    @Test func renamingAFolderGroupPinsItsName() {
        var state = WorkspaceState(groups: [
            SessionGroup(id: g1, name: "shop", color: .palette(.blue), origin: .folder(path: "/work/shop", repoCount: 2,
                                                                             customName: false)),
            SessionGroup(id: g2, name: "Manual", color: .palette(.amber)),
        ])
        let renamedFolder = state.renameGroup(g1, to: " Webshop ")
        let renamedManual = state.renameGroup(g2, to: "Hand")
        #expect(renamedFolder)
        #expect(renamedManual)
        #expect(state.groups[0].name == "Webshop")
        #expect(state.groups[0].origin == .folder(path: "/work/shop", repoCount: 2, customName: true))
        #expect(state.groups[1].origin == .plain)
    }

    @Test func addGroupCreatesAManualGroup() {
        var state = WorkspaceState()
        state.addGroup(named: "X", id: g1)
        #expect(state.groups[0].origin == .plain)
        #expect(!state.groups[0].isFolderGroup)
    }
}

@Suite struct BucketMoveTests {
    private let state = WorkspaceState(groups: [SessionGroup(id: g1, name: "One", color: .palette(.blue))])

    @Test func independentSessionMovesIntoAGroupAndBack() {
        var membership: Membership = [:]
        #expect(state.moveSession("i", isIndependent: true, to: .group(g1), membership: &membership))
        #expect(membership == ["i": g1])
        #expect(state.moveSession("i", isIndependent: true, to: .ungrouped, membership: &membership))
        #expect(membership == [:])
        #expect(SessionBucket.of(token: "i", isIndependent: true, membership: membership, groups: state.groups)
            == .independent)
    }

    @Test func projectSessionCannotMoveToIndependent() {
        var membership: Membership = ["p": g1]
        #expect(!state.moveSession("p", isIndependent: false, to: .independent, membership: &membership))
        #expect(membership == ["p": g1])
    }

    @Test func movingToIndependentClearsTheGroup() {
        var membership: Membership = ["i": g1]
        #expect(state.moveSession("i", isIndependent: true, to: .independent, membership: &membership))
        #expect(membership == [:])
    }

    @Test func unknownGroupIsRefused() {
        var membership: Membership = [:]
        #expect(!state.moveSession("i", isIndependent: true, to: .group(g2), membership: &membership))
        #expect(membership == [:])
    }
}
