import Foundation
import Testing
@testable import StellwerkCore

private let clients = SessionGroup(id: WorkspaceFixtures.groupID(1), name: "clients", color: .palette(.blue),
                                   origin: .folder(path: "/work/clients", repoCount: 1, customName: false))
private let shop = SessionGroup(id: WorkspaceFixtures.groupID(2), name: "shop", color: .palette(.amber),
                                origin: .folder(path: "/work/clients/shop", repoCount: 2, customName: false))
private let manual = SessionGroup(id: WorkspaceFixtures.groupID(3), name: "Manual", color: .palette(.green))
private let foo = SessionGroup(id: WorkspaceFixtures.groupID(4), name: "foo", color: .palette(.red),
                               origin: .folder(path: "/a/foo", repoCount: 1, customName: false))
private let groups = [clients, shop, manual, foo]
private let used = WorkspaceFixtures.start

private func resolve(_ path: String, _ known: [KnownProject] = [], mode: GroupMode = .fromFolders) -> GroupID? {
    ProjectGroups.resolve(path: path, knownProjects: known, groups: groups, mode: mode)
}

@Suite struct ProjectGroupsTests {
    @Test func storedGroupWins() {
        let known = [KnownProject(path: "/work/clients/shop/api", group: .group(manual.id), lastUsed: used)]
        #expect(resolve("/work/clients/shop/api/", known) == manual.id)
    }

    @Test func noneMeansNoGroupEvenInsideAFolderGroup() {
        let known = [KnownProject(path: "/work/clients/shop/api", group: .noGroup, lastUsed: used)]
        #expect(resolve("/work/clients/shop/api", known) == nil)
    }

    @Test func deletedStoredGroupFallsBackToTheFolderGroup() {
        let known = [KnownProject(path: "/work/clients/shop/api", group: .group(WorkspaceFixtures.groupID(9)),
                                  lastUsed: used)]
        #expect(resolve("/work/clients/shop/api", known) == shop.id)
    }

    @Test func unsetAndUnknownProjectsTakeTheNearestAncestor() {
        let known = [KnownProject(path: "/work/clients/shop/api", group: .unset, lastUsed: used)]
        #expect(resolve("/work/clients/shop/api", known) == shop.id)
        #expect(resolve("/work/clients/billing") == clients.id)
        #expect(resolve("/work/clients") == clients.id)
        #expect(resolve("/work/other") == nil)
    }

    @Test func folderComparisonUsesWholeComponents() {
        #expect(resolve("/a/foobar/x") == nil)
        #expect(resolve("/a/foo/x") == foo.id)
    }

    @Test func manualModeIgnoresFolderGroups() {
        #expect(resolve("/work/clients/shop/api", mode: .manual) == nil)
        let known = [KnownProject(path: "/work/x", group: .group(manual.id), lastUsed: used)]
        #expect(resolve("/work/x", known, mode: .manual) == manual.id)
    }
}
