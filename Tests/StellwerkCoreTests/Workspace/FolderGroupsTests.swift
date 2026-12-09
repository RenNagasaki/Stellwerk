import Foundation
import Testing
@testable import StellwerkCore

private let main = "/work"

private func scan(_ groups: [(String, Int)], complete: Bool = true) -> FolderScanResult {
    .scanned(groups.map { DetectedFolderGroup(path: $0.0, repoCount: $0.1) }, complete: complete)
}

private func folder(_ path: String, _ count: Int, custom: Bool = false) -> GroupOrigin {
    .folder(path: path, repoCount: count, customName: custom)
}

private func state(mode: GroupNameMode = .folderName, groups: [SessionGroup] = []) -> WorkspaceState {
    WorkspaceState(groups: groups, settings: AppSettings(mainFolder: main, groupMode: .fromFolders, groupNameMode: mode))
}

@Suite struct FolderGroupsReconcileTests {
    @Test func newFoldersAreAppendedInPathOrderWithNextColours() {
        var s = state(groups: [SessionGroup(id: WorkspaceFixtures.groupID(1), name: "Mine", color: .palette(.blue))])
        let changed = FolderGroups.reconcile(state: &s, result: scan([("/work/web", 1), ("/work/clients/shop", 3)]),
                                             mainFolder: main)
        #expect(changed)
        #expect(s.groups.map(\.name) == ["Mine", "shop", "web"])
        #expect(s.groups.map(\.color) == [.palette(.blue), .palette(.amber), .palette(.green)])
        #expect(s.groups.map(\.origin) == [.plain, folder("/work/clients/shop", 3), folder("/work/web", 1)])
    }

    @Test func knownFolderUpdatesCountAndNameFollowsTheMode() {
        var s = state()
        FolderGroups.reconcile(state: &s, result: scan([("/work/clients/shop", 3)]), mainFolder: main)
        let id = s.groups[0].id
        s.settings.groupNameMode = .wholePath
        #expect(FolderGroups.reconcile(state: &s, result: scan([("/work/clients/shop", 5)]), mainFolder: main))
        #expect(s.groups == [SessionGroup(id: id, name: "clients/shop", color: .palette(.blue),
                                          origin: folder("/work/clients/shop", 5))])
    }

    @Test func renamedFolderGroupKeepsItsName() {
        var s = state()
        FolderGroups.reconcile(state: &s, result: scan([("/work/shop", 1)]), mainFolder: main)
        s.renameGroup(s.groups[0].id, to: "Webshop")
        s.settings.groupNameMode = .wholePath
        FolderGroups.reconcile(state: &s, result: scan([("/work/shop", 2)]), mainFolder: main)
        #expect(s.groups.map(\.name) == ["Webshop"])
        #expect(s.groups[0].origin == folder("/work/shop", 2, custom: true))
    }

    @Test func vanishedFolderTurnsManualAfterACompleteScan() {
        var s = state()
        FolderGroups.reconcile(state: &s, result: scan([("/work/a", 1), ("/work/b", 2)]), mainFolder: main)
        #expect(FolderGroups.reconcile(state: &s, result: scan([("/work/b", 2)]), mainFolder: main))
        #expect(s.groups.map(\.name) == ["a", "b"])
        #expect(s.groups.map(\.origin) == [.manual(formerFolder: "/work/a"), folder("/work/b", 2)])
    }

    @Test func incompleteScanAddsAndUpdatesButTurnsNothingManual() {
        var s = state()
        FolderGroups.reconcile(state: &s, result: scan([("/work/a", 1), ("/work/b", 2)]), mainFolder: main)
        FolderGroups.reconcile(state: &s, result: scan([("/work/b", 4), ("/work/c", 1)], complete: false),
                               mainFolder: main)
        #expect(s.groups.map(\.origin) == [folder("/work/a", 1), folder("/work/b", 4), folder("/work/c", 1)])
    }

    @Test func missingMainFolderChangesNothing() {
        var s = state()
        FolderGroups.reconcile(state: &s, result: scan([("/work/a", 1)]), mainFolder: main)
        let before = s
        #expect(!FolderGroups.reconcile(state: &s, result: .mainFolderMissing, mainFolder: main))
        #expect(s == before)
    }

    @Test func sameResultTwiceReportsNoChange() {
        var s = state()
        FolderGroups.reconcile(state: &s, result: scan([("/work/a", 1)]), mainFolder: main)
        #expect(!FolderGroups.reconcile(state: &s, result: scan([("/work/a", 1)]), mainFolder: main))
    }

    @Test func manualAndBackKeepsGroupIDsWithoutDuplicates() {
        var s = state()
        FolderGroups.reconcile(state: &s, result: scan([("/work/a", 1), ("/work/b", 2)]), mainFolder: main)
        let ids = s.groups.map(\.id)
        #expect(FolderGroups.convertAllToManual(state: &s))
        #expect(s.groups.map(\.origin) == [.manual(formerFolder: "/work/a"), .manual(formerFolder: "/work/b")])
        #expect(!FolderGroups.convertAllToManual(state: &s))
        FolderGroups.reconcile(state: &s, result: scan([("/work/a", 1), ("/work/b", 3)]), mainFolder: main)
        #expect(s.groups.map(\.id) == ids)
        #expect(s.groups.map(\.origin) == [folder("/work/a", 1), folder("/work/b", 3)])
    }

    @Test func groupRenamedWhileManualKeepsTheNameWhenTurnedBack() {
        var s = state()
        FolderGroups.reconcile(state: &s, result: scan([("/work/a", 1)]), mainFolder: main)
        FolderGroups.convertAllToManual(state: &s)
        s.renameGroup(s.groups[0].id, to: "Alpha")
        FolderGroups.reconcile(state: &s, result: scan([("/work/a", 1)]), mainFolder: main)
        #expect(s.groups.map(\.name) == ["Alpha"])
        #expect(s.groups[0].origin == folder("/work/a", 1, custom: true))
    }

    @Test func equalFolderNamesGetParentComponents() {
        var s = state()
        FolderGroups.reconcile(state: &s, result: scan([("/work/x/api", 1), ("/work/y/api", 1), ("/work/web", 1)]),
                               mainFolder: main)
        #expect(s.groups.map(\.name) == ["web", "x/api", "y/api"])
    }
}

@Suite struct FolderGroupNamesTests {
    @Test func folderNameModeUsesTheLastComponentUntilNamesClash() {
        let names = FolderGroups.names(for: ["/work/a/x/api", "/work/b/x/api", "/work/tools", "/work/c/api"],
                                       mainFolder: main, mode: .folderName)
        #expect(names == ["/work/a/x/api": "a/x/api", "/work/b/x/api": "b/x/api", "/work/tools": "tools",
                          "/work/c/api": "c/api"])
    }

    @Test func wholePathModeIsRelativeToTheMainFolder() {
        let names = FolderGroups.names(for: ["/work/clients/shop", "/work/web"], mainFolder: "/work/", mode: .wholePath)
        #expect(names == ["/work/clients/shop": "clients/shop", "/work/web": "web"])
    }

    @Test func namesNeverReachAboveTheMainFolder() {
        let names = FolderGroups.names(for: ["/work/api", "/work/x/api"], mainFolder: main, mode: .folderName)
        #expect(names == ["/work/api": "api", "/work/x/api": "x/api"])
    }

    @Test func pathOutsideTheMainFolderFallsBackToItsLastComponent() {
        #expect(FolderGroups.names(for: ["/elsewhere/shop"], mainFolder: main, mode: .wholePath)
            == ["/elsewhere/shop": "shop"])
    }
}
