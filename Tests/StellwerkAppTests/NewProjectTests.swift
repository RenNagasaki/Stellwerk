import Foundation
@testable import Stellwerk
import StellwerkCore
import Testing

@Suite("New project dialog and empty state")
@MainActor
struct NewProjectTests {
    /// A git repo at `projects/<name>` on `branch`.
    @discardableResult
    private func repo(_ h: AppHarness, _ name: String, branch: String = "main") throws -> String {
        let url = try h.folder(name)
        let git = url.appendingPathComponent(".git", isDirectory: true)
        try FileManager.default.createDirectory(at: git, withIntermediateDirectories: true)
        try Data("ref: refs/heads/\(branch)\n".utf8).write(to: git.appendingPathComponent("HEAD"))
        return ProjectPath.standardize(url.path)
    }

    private func path(_ h: AppHarness, _ name: String) throws -> String {
        ProjectPath.standardize(try h.folder(name).path)
    }

    /// Detection mode on `projects/code` with one folder group `projects/code/<name>`, applied through a scan.
    private func detectGroup(_ h: AppHarness, _ name: String) async throws -> GroupID {
        let main = try path(h, "code")
        let folder = try path(h, "code/\(name)")
        h.scanner.setImmediate(.scanned([DetectedFolderGroup(path: folder, repoCount: 1)], complete: true))
        var draft = h.model.workspace.state.settings
        draft.mainFolder = main
        draft.groupMode = .fromFolders
        h.model.saveSettings(draft)
        let model = h.model
        try await waitUntil("folder group") { model.workspace.state.groups.contains { $0.folderPath == folder } }
        return try #require(model.workspace.state.groups.first { $0.folderPath == folder }?.id)
    }

    private func openSheet(_ h: AppHarness) throws -> NewProjectModel {
        h.model.openNewProject()
        return try #require(h.model.newProject)
    }

    private func waitLoaded(_ sheet: NewProjectModel) async throws -> [FolderEntry] {
        var entries: [FolderEntry]?
        try await waitUntil("listing of \(sheet.currentFolder)") {
            if case let .loaded(loaded) = sheet.listing { entries = loaded }
            return entries != nil
        }
        return try #require(entries)
    }

    // MARK: Defaults

    @Test("group default: known project's group, else detected group, else selected session's group, else no group")
    func groupDefaults() async throws {
        try await withHarness { h in
            let work = try await detectGroup(h, "work")
            let shop = try h.addGroup("Shop")
            let knownInShop = try repo(h, "code/work/known-shop")
            let knownNone = try repo(h, "code/work/known-none")
            let fresh = try repo(h, "code/work/fresh")
            let outside = try repo(h, "outside")
            h.model.workspace.update { state in
                state.recordProjectUse(path: knownInShop, group: .group(shop), at: Date())
                state.recordProjectUse(path: knownNone, group: .noGroup, at: Date())
            }

            let sheet = try openSheet(h)
            #expect(sheet.defaultGroup == .noGroup)
            sheet.select(knownInShop)
            #expect(sheet.groupOption == .group(shop))
            sheet.select(knownNone)
            #expect(sheet.groupOption == .noGroup)
            sheet.select(fresh)
            #expect(sheet.groupOption == .detected(work))
            #expect(sheet.detectedGroup?.id == work)
            #expect(sheet.otherGroups.map(\.group.id) == [shop])
            sheet.select(outside)
            #expect(sheet.groupOption == .noGroup)
            #expect(sheet.detectedGroup == nil)
            h.model.closeSheet()

            let grouped = try await h.newSession("grouped")
            h.model.moveSession(grouped, to: .group(shop))
            h.model.select(grouped)
            let second = try openSheet(h)
            second.select(outside)
            #expect(second.groupOption == .group(shop))
            #expect(second.otherGroups.map(\.openCount) == [0, 1])
            second.select(fresh)
            #expect(second.groupOption == .detected(work))
        }
    }

    @Test("a group the user picked stays when another folder is selected")
    func pickedGroupStays() async throws {
        try await withHarness { h in
            let shop = try h.addGroup("Shop")
            let sheet = try openSheet(h)
            sheet.select(try repo(h, "a"))
            sheet.chooseGroup(.group(shop))
            sheet.select(try repo(h, "b"))
            #expect(sheet.groupOption == .group(shop))
            #expect(sheet.groupTitle == "Shop")
        }
    }

    // MARK: Start folder and browsing

    @Test("start folder: main folder, else last folder, else home; a missing one is skipped")
    func startFolderFallback() async throws {
        try await withHarness { h in
            let main = try path(h, "main")
            let last = try path(h, "last")
            let home = ProjectPath.standardize(h.home.path)
            h.model.workspace.update { state in
                state.settings.mainFolder = main
                state.lastFolder = last
            }
            #expect(try openSheet(h).currentFolder == main)
            h.model.closeSheet()

            try FileManager.default.removeItem(atPath: main)
            #expect(try openSheet(h).currentFolder == last)
            h.model.closeSheet()

            try FileManager.default.removeItem(atPath: last)
            let sheet = try openSheet(h)
            #expect(sheet.currentFolder == home)
            #expect(sheet.breadcrumb.map(\.title) == ["~"])
            #expect(try await waitLoaded(sheet).isEmpty)
        }
    }

    @Test("browsing: listing rows, select, double click enters a folder and only selects a repo, back, breadcrumb")
    func browsing() async throws {
        try await withHarness { h in
            let code = try path(h, "code")
            let api = try repo(h, "code/api", branch: "feature/payment-v2")
            let archive = try path(h, "code/_archiv")
            try repo(h, "code/_archiv/old")
            h.model.workspace.update { $0.settings.mainFolder = code }
            try await h.newSession("code/api")

            let sheet = try openSheet(h)
            #expect(sheet.currentFolder == code)
            let entries = try await waitLoaded(sheet)
            #expect(entries.map(\.name) == ["_archiv", "api"])
            #expect(entries.map(\.kind) == [.folder(repoCount: 1), .repo(branch: "feature/payment-v2", detachedCommit: nil)])
            #expect(sheet.openCounts[api] == 1)
            #expect(sheet.selection == nil)
            #expect(!sheet.canStart)

            sheet.activate(entries[1])
            #expect(sheet.currentFolder == code)
            #expect(sheet.selection == api)
            #expect(sheet.canStart)
            sheet.select(archive)
            #expect(sheet.selection == archive)

            sheet.activate(entries[0])
            #expect(sheet.currentFolder == archive)
            #expect(sheet.selection == nil)
            #expect(try await waitLoaded(sheet).map(\.name) == ["old"])
            #expect(sheet.parentFolder == code)
            #expect(sheet.displayName(of: code) == "code")

            sheet.goToParent()
            #expect(sheet.currentFolder == code)
            #expect(try await waitLoaded(sheet).count == 2)

            let projects = try path(h, "")
            let crumbs = sheet.breadcrumb
            #expect(crumbs.first?.title == "/")
            #expect(crumbs.last == NewProjectModel.Crumb(title: "code", path: code))
            #expect(crumbs.dropLast().last?.path == projects)
            sheet.navigate(to: projects)
            #expect(sheet.currentFolder == projects)

            sheet.navigate(to: h.home.path)
            #expect(sheet.breadcrumb.map(\.title) == ["~"])
            #expect(sheet.displayName(of: ProjectPath.standardize(h.home.path)) == "~")
            sheet.navigate(to: "/")
            #expect(sheet.parentFolder == nil)
            #expect(sheet.breadcrumb == [NewProjectModel.Crumb(title: "/", path: "/")])
        }
    }

    @Test("breadcrumb inside the home folder starts at ~ and each crumb is the folder above")
    func breadcrumbInHome() async throws {
        try await withHarness { h in
            let home = ProjectPath.standardize(h.home.path)
            let deep = h.home.appendingPathComponent("code/arbeit", isDirectory: true)
            try FileManager.default.createDirectory(at: deep, withIntermediateDirectories: true)
            let sheet = try openSheet(h)
            sheet.navigate(to: deep.path)
            #expect(sheet.breadcrumb == [
                NewProjectModel.Crumb(title: "~", path: home),
                NewProjectModel.Crumb(title: "code", path: home + "/code"),
                NewProjectModel.Crumb(title: "arbeit", path: home + "/code/arbeit"),
            ])
            sheet.navigate(to: sheet.breadcrumb[1].path)
            #expect(sheet.currentFolder == home + "/code")
        }
    }

    @Test("an unreadable folder shows the unreadable state instead of a list")
    func unreadableFolder() async throws {
        try await withHarness { h in
            let locked = try path(h, "locked")
            try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked)
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked) }
            let sheet = try openSheet(h)
            sheet.navigate(to: locked)
            try await waitUntil("unreadable") { sheet.listing == .unreadable }
        }
    }

    @Test("a listing that arrives after the next navigation is dropped")
    func staleListingDropped() async throws {
        let lister = ControlledLister()
        try await withHarness(lister: lister) { h in
            let home = ProjectPath.standardize(h.home.path)
            let other = try path(h, "other")
            let sheet = try openSheet(h)
            try await waitUntil("listing of home asked") { lister.pendingFolders == [home] }
            sheet.navigate(to: other)
            #expect(sheet.listing == .loading)
            try await waitUntil("listing of other asked") { lister.pendingFolders == [home, other] }

            let fresh = [FolderEntry(name: "fresh", path: other + "/fresh", kind: .folder(repoCount: 0))]
            lister.answer(other, with: fresh)
            try await waitUntil("new listing") { sheet.listing == .loaded(fresh) }
            lister.answer(home, with: [FolderEntry(name: "stale", path: home + "/stale", kind: .folder(repoCount: nil))])
            try await waitUntil("stale listing returned") { sheet.finishedListings == 2 }
            #expect(sheet.listing == .loaded(fresh))
        }
    }

    @Test("Recent chips: the last three known projects; a chip shows its parent and selects the project")
    func recentChips() async throws {
        try await withHarness { h in
            let paths = try ["one", "two", "three", "four"].map { try repo(h, "recent/\($0)") }
            h.model.workspace.update { state in
                for (index, path) in paths.enumerated() {
                    state.recordProjectUse(path: path, group: nil, at: Date(timeIntervalSince1970: Double(index)))
                }
            }
            let sheet = try openSheet(h)
            #expect(sheet.recentProjects.map(\.label) == ["four", "three", "two"])
            let parent = try path(h, "recent")
            sheet.openRecent(paths[2])
            #expect(sheet.currentFolder == parent)
            #expect(sheet.selection == paths[2])
        }
    }

    // MARK: Start

    @Test("start as tab: records the project and last folder, names the session, closes the sheet")
    func startAsTab() async throws {
        try await withHarness { h in
            let api = try repo(h, "code/api")
            let sheet = try openSheet(h)
            sheet.select(api)
            sheet.sessionName = "  Checkout  "
            let token = try #require(sheet.start())

            let session = try #require(h.model.session(token))
            #expect(session.folder.path == api)
            #expect(h.model.displayName(of: session) == "Checkout")
            #expect(h.model.selectedToken == token)
            #expect(h.model.workspace.state.arrangement == .tabs)
            #expect(h.model.bucket(of: token) == .ungrouped)
            #expect(h.model.sheet == nil)
            #expect(h.model.newProject == nil)
            #expect(h.model.workspace.state.knownProjects == [KnownProject(path: api, group: .noGroup, lastUsed: h.clock.now)])
            let code = try path(h, "code")
            #expect(h.model.workspace.state.lastFolder == code)
        }
    }

    @Test("start as column beside opens side by side next to the focused session")
    func startAsColumnBeside() async throws {
        try await withHarness { h in
            let first = try await h.newSession("first")
            let sheet = try openSheet(h)
            sheet.select(try repo(h, "second"))
            sheet.openAs = .columnBeside
            let token = try #require(sheet.start())
            #expect(h.model.workspace.state.arrangement == .sideBySide)
            #expect(h.model.splitTokens == [first, token])
            #expect(h.model.selectedToken == token)
        }
    }

    @Test("a new group is created on start with the next colour; an empty name cannot start")
    func newGroup() async throws {
        try await withHarness { h in
            let shop = try h.addGroup("Shop")
            let sheet = try openSheet(h)
            sheet.select(try repo(h, "payments"))
            sheet.chooseGroup(.newGroup)
            sheet.newGroupName = "   "
            #expect(!sheet.canStart)
            #expect(sheet.start() == nil)
            #expect(h.model.workspace.state.groups.map(\.id) == [shop])
            #expect(h.model.sessions.isEmpty)

            sheet.newGroupName = " Payments "
            #expect(sheet.groupTitle == "Payments")
            let token = try #require(sheet.start())
            let groups = h.model.workspace.state.groups
            #expect(groups.map(\.name) == ["Shop", "Payments"])
            #expect(groups[1].color != groups[0].color)
            #expect(!groups[1].isFolderGroup)
            #expect(h.model.bucket(of: token) == .group(groups[1].id))
            #expect(h.model.workspace.state.knownProjects.first?.group == .group(groups[1].id))
        }
    }

    @Test("a second start of the same sheet starts nothing")
    func doubleStart() async throws {
        try await withHarness { h in
            let sheet = try openSheet(h)
            sheet.select(try repo(h, "api"))
            #expect(sheet.start() != nil)
            #expect(!sheet.canStart)
            #expect(sheet.start() == nil)
            #expect(h.model.sessions.count == 1)
        }
    }

    @Test("the recorded choice: kept detected group -> unset, picked group -> group, No group -> noGroup")
    func recordedChoice() async throws {
        try await withHarness { h in
            let work = try await detectGroup(h, "work")
            let shop = try h.addGroup("Shop")
            let kept = try repo(h, "code/work/kept")
            let picked = try repo(h, "code/work/picked")
            let none = try repo(h, "code/work/none")

            var sheet = try openSheet(h)
            sheet.select(kept)
            let keptToken = try #require(sheet.start())
            #expect(h.model.workspace.state.knownProject(at: kept)?.group == .unset)
            #expect(h.model.bucket(of: keptToken) == .group(work))

            sheet = try openSheet(h)
            sheet.select(picked)
            sheet.chooseGroup(.group(shop))
            let pickedToken = try #require(sheet.start())
            #expect(h.model.workspace.state.knownProject(at: picked)?.group == .group(shop))
            #expect(h.model.bucket(of: pickedToken) == .group(shop))

            sheet = try openSheet(h)
            sheet.select(none)
            sheet.chooseGroup(.noGroup)
            let noneToken = try #require(sheet.start())
            #expect(h.model.workspace.state.knownProject(at: none)?.group == .noGroup)
            #expect(h.model.bucket(of: noneToken) == .ungrouped)
        }
    }

    // MARK: Empty state

    @Test("the main folder card saves the chosen folder through the settings; detection mode scans it")
    func mainFolderCard() async throws {
        try await withHarness { h in
            let code = try path(h, "code")
            h.picker.queue = [URL(fileURLWithPath: code)]
            await h.model.chooseMainFolder()
            #expect(h.picker.purposes == [.mainFolder])
            #expect(h.model.workspace.state.settings.mainFolder == code)
            #expect(h.model.workspace.state.settings.groupMode == .manual)

            h.model.workspace.update { $0.settings.groupMode = .fromFolders }
            h.scanner.setImmediate(.scanned([], complete: true))
            let other = try path(h, "other")
            h.picker.queue = [URL(fileURLWithPath: other)]
            await h.model.chooseMainFolder()
            #expect(h.model.workspace.state.settings.mainFolder == other)
            try await waitUntil("scan of the new main folder") { h.scanner.requests.last.map(ProjectPath.standardize) == other }

            h.model.openSettings()
            await h.model.chooseMainFolder()
            #expect(h.picker.requests == 2)
        }
    }

    @Test("the start screen's cards are refused while a sheet is open")
    func cardsDisabledWhileModal() async throws {
        try await withHarness { h in
            #expect(h.model.sessions.isEmpty)
            h.model.openIndependent()
            h.model.openNewProject()
            #expect(h.model.sheet == .independent)
            #expect(h.model.newProject == nil)
        }
    }
}
