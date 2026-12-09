import Foundation
@testable import Stellwerk
import StellwerkCore
import Testing

@Suite("Projects, independent sessions and settings")
@MainActor
struct ProjectsAndSettingsTests {
    /// Main folder `projects/code` in detection mode with a folder group per name, applied through a scan.
    private func detect(_ h: AppHarness, groups names: [String]) async throws -> (main: String, groups: [String: GroupID]) {
        let main = ProjectPath.standardize(try h.folder("code").path)
        let detected = try names.map { name in
            DetectedFolderGroup(path: ProjectPath.standardize(try h.folder("code/\(name)").path), repoCount: 2)
        }
        h.scanner.setImmediate(.scanned(detected, complete: true))
        var draft = h.model.workspace.state.settings
        draft.mainFolder = main
        draft.groupMode = .fromFolders
        h.model.saveSettings(draft)
        let model = h.model
        try await waitUntil("folder groups") { model.workspace.state.groups.filter(\.isFolderGroup).count == names.count }
        var ids: [String: GroupID] = [:]
        for group in model.workspace.state.groups {
            if let path = group.folderPath { ids[URL(fileURLWithPath: path).lastPathComponent] = group.id }
        }
        return (main, ids)
    }

    // MARK: Plus menu

    @Test("a plus menu entry starts in the project folder and its group and updates only the last use")
    func plusMenuStart() async throws {
        try await withHarness { h in
            let shop = try h.addGroup("Shop")
            let api = try h.folder("webshop-api")
            let path = ProjectPath.standardize(api.path)
            h.model.workspace.update { $0.recordProjectUse(path: path, group: .group(shop), at: Date(timeIntervalSince1970: 0)) }

            let rows = h.model.plusMenuProjects
            #expect(rows == [PlusMenuProject(path: path, label: "webshop-api", groupName: "Shop", openCount: 0, isMissing: false)])

            h.clock.advance(by: 60)
            let token = try #require(h.model.startKnownProject(path: path))
            #expect(h.model.session(token)?.folder.path == path)
            #expect(h.model.bucket(of: token) == .group(shop))
            #expect(h.model.selectedToken == token)
            #expect(h.model.workspace.state.knownProjects == [KnownProject(path: path, group: .group(shop), lastUsed: h.clock.now)])
            #expect(h.model.plusMenuProjects.first?.openCount == 1)
        }
    }

    @Test("plus menu: recently used first, no group, missing folder disabled, remove from list keeps the folder")
    func plusMenuRows() async throws {
        try await withHarness { h in
            let old = ProjectPath.standardize(try h.folder("old").path)
            let new = ProjectPath.standardize(try h.folder("new").path)
            let gone = ProjectPath.standardize(try h.folder("gone").path)
            try FileManager.default.removeItem(atPath: gone)
            h.model.workspace.update { state in
                state.recordProjectUse(path: old, group: .noGroup, at: Date(timeIntervalSince1970: 10))
                state.recordProjectUse(path: new, group: nil, at: Date(timeIntervalSince1970: 30))
                state.recordProjectUse(path: gone, group: nil, at: Date(timeIntervalSince1970: 20))
            }
            let rows = h.model.plusMenuProjects
            #expect(rows.map(\.label) == ["new", "gone", "old"])
            #expect(rows.map(\.groupName) == [nil, nil, nil])
            #expect(rows.map(\.isMissing) == [false, true, false])

            #expect(h.model.startKnownProject(path: gone) == nil)
            #expect(h.model.sessions.isEmpty)
            #expect(h.model.startKnownProject(path: "/not/known") == nil)

            h.model.removeKnownProject(path: old)
            #expect(h.model.plusMenuProjects.map(\.label) == ["new", "gone"])
            #expect(FileManager.default.fileExists(atPath: old))
        }
    }

    @Test("a known project with No group stays ungrouped even when a grouped session is selected")
    func knownProjectWithoutGroup() async throws {
        try await withHarness { h in
            let shop = try h.addGroup("Shop")
            let grouped = try await h.newSession("grouped")
            h.model.moveSession(grouped, to: .group(shop))
            let path = ProjectPath.standardize(try h.folder("solo").path)
            h.model.workspace.update { $0.recordProjectUse(path: path, group: .noGroup, at: Date()) }
            h.model.select(grouped)
            let token = try #require(h.model.startKnownProject(path: path))
            #expect(h.model.bucket(of: token) == .ungrouped)
        }
    }

    @Test("a plus menu start uses the group the row shows, never the selected session's group")
    func plusMenuStartIgnoresSelection() async throws {
        try await withHarness { h in
            let shop = try h.addGroup("Shop")
            let grouped = try await h.newSession("grouped")
            h.model.moveSession(grouped, to: .group(shop))
            let path = ProjectPath.standardize(try h.folder("loose").path)
            h.model.workspace.update { $0.recordProjectUse(path: path, group: .unset, at: Date()) }
            h.model.select(grouped)
            let row = try #require(h.model.plusMenuProjects.first { $0.path == path })
            #expect(row.groupName == nil)
            let token = try #require(h.model.startKnownProject(path: path))
            #expect(h.model.bucket(of: token) == .ungrouped)
        }
    }

    // MARK: Independent sessions

    @Test("Cmd+N flow creates <root>/<date>-<slug> in the injected time zone and starts there with the user name")
    func independentFlow() async throws {
        try await withHarness { h in
            let shop = try h.addGroup("Shop")
            let grouped = try await h.newSession("grouped")
            h.model.moveSession(grouped, to: .group(shop))
            h.model.select(grouped)
            // 2026-12-06 23:30 UTC is 2026-12-07 in Berlin.
            h.clock.now = Date(timeIntervalSince1970: 1_796_599_800)

            h.model.openIndependent()
            #expect(h.model.sheet == .independent)
            let token = try #require(await h.model.startIndependent(name: "Mein Mac macht Probleme!"))

            let expected = h.home.appendingPathComponent("claude-sessions/2026-12-07-mein-mac-macht-probleme")
            let session = try #require(h.model.session(token))
            #expect(session.folder.path == ProjectPath.standardize(expected.path))
            #expect(FileManager.default.fileExists(atPath: expected.path))
            #expect(session.isIndependent)
            #expect(h.model.displayName(of: session) == "Mein Mac macht Probleme!")
            #expect(h.model.bucket(of: token) == .independent)
            #expect(h.model.selectedToken == token)
            #expect(h.model.sheet == nil)
            #expect(h.model.sections.map(\.key) == [.independent, .group(shop)])
            let summary = try #require(h.model.summaries.first { $0.token == token })
            #expect(h.model.projectLabel(of: summary, labels: h.model.projectLabels) == "project.none")
            #expect(h.model.workspace.state.knownProjects.count == 1)

            let second = try #require(await h.model.startIndependent(name: ""))
            #expect(h.model.session(second)?.folder.lastPathComponent == "2026-12-07-session")
            #expect(h.model.userNames[second] == nil)
        }
    }

    @Test("an independent root that cannot be created shows the error in the sheet and starts nothing")
    func independentFailure() async throws {
        try await withHarness { h in
            let blocker = h.home.appendingPathComponent("claude-sessions")
            try Data("file".utf8).write(to: blocker)
            h.model.openIndependent()
            #expect(await h.model.startIndependent(name: "x") == nil)
            #expect(h.model.sessions.isEmpty)
            #expect(h.model.sheet == .independent)
            // The test runner's bundle has no strings, so the lookup returns the key.
            #expect(h.model.independentError == "independent.failed")
            #expect(!h.model.isStarting)
        }
    }

    @Test("independent sessions: into a group and back via Ungrouped, project sessions refused by Independent")
    func independentMoves() async throws {
        try await withHarness { h in
            let shop = try h.addGroup("Shop")
            let solo = try await h.newIndependent("Solo")
            let project = try await h.newSession("api")
            #expect(ContextMenuItem.session(solo, in: h.model).contains(
                .moveToGroup(choices: [.group(shop), .independent], current: .independent)
            ))
            #expect(h.model.moveSession(solo, to: .group(shop)))
            #expect(h.model.bucket(of: solo) == .group(shop))
            #expect(h.model.moveSession(solo, to: .ungrouped))
            #expect(h.model.bucket(of: solo) == .independent)
            #expect(!h.model.moveSession(project, to: .independent))
            #expect(h.model.bucket(of: project) == .ungrouped)
            #expect(h.model.sessions(in: .ungrouped).map(\.token) == [project])
            #expect(h.model.sessions(in: .independent).map(\.token) == [solo])

            h.model.select(solo)
            let context = try #require(GroupContext(model: h.model))
            #expect(context.bucket == .independent)
            #expect(context.title == "section.independent")
            h.model.showSideBySide(.independent)
            #expect(h.model.split.layout.source == .independent)
            #expect(h.model.splitTokens == [solo])
        }
    }

    @Test("Stop all of Ungrouped leaves independent sessions running")
    func stopAllUngrouped() async throws {
        try await withHarness(live: true) { h in
            let project = try await h.newSession("api")
            let solo = try await h.newIndependent("Solo")
            _ = try await h.waitStarted("api")
            let folder = try #require(h.model.session(solo)?.folder)
            try await waitUntil("independent stub started") {
                FileManager.default.fileExists(atPath: folder.appendingPathComponent(StubClaude.pidFileName).path)
            }
            #expect(ContextMenuItem.bucket(.ungrouped, in: h.model) == [
                .allSideBySide, .pauseAll(enabled: true), .resumeAll(enabled: false), .stopAll(enabled: true),
            ])
            h.model.requestStopAll(h.model.liveTokens(in: .ungrouped))
            guard case let .stopAll(tokens) = h.model.confirmation else {
                Issue.record("Stop all did not ask first")
                return
            }
            #expect(tokens == [project])
            h.model.confirm(.stopAll(tokens))
            try await waitUntil("project session ended") { !h.model.isLive(project) }
            #expect(h.model.isLive(solo))
        }
    }

    // MARK: Folder groups

    @Test("a session started inside a folder group's folder joins it over the selected session's group")
    func folderGroupJoin() async throws {
        try await withHarness { h in
            let manual = try h.addGroup("Manual")
            let other = try await h.newSession("other")
            h.model.moveSession(other, to: .group(manual))
            let (_, groups) = try await detect(h, groups: ["shop"])
            let shop = try #require(groups["shop"])
            h.model.select(other)
            h.clock.advance(by: 1)
            let token = try await h.newSession("code/shop/webshop-api")
            #expect(h.model.bucket(of: token) == .group(shop))
            #expect(h.model.plusMenuProjects.first?.groupName == "shop")
        }
    }

    @Test("Dissolve is not offered for a folder group and is refused")
    func folderGroupNotDissolvable() async throws {
        try await withHarness { h in
            let (_, groups) = try await detect(h, groups: ["shop"])
            let shop = try #require(h.model.workspace.state.group(groups["shop"]))
            let items = ContextMenuItem.group(shop, in: h.model)
            #expect(!items.contains(.dissolve))
            #expect(items.last == .stopAll(enabled: false))
            h.model.dissolveGroup(shop.id)
            #expect(h.model.workspace.state.group(shop.id) != nil)
        }
    }

    @Test("an older scan result arriving after a newer one is ignored")
    func staleScanIgnored() async throws {
        try await withHarness { h in
            let main = ProjectPath.standardize(try h.folder("code").path)
            var draft = h.model.workspace.state.settings
            draft.mainFolder = main
            draft.groupMode = .fromFolders
            h.model.saveSettings(draft)
            let scanner = h.scanner
            try await waitUntil("first scan asked") { scanner.pendingCount == 1 }
            h.model.saveSettings(draft)
            try await waitUntil("second scan asked") { scanner.pendingCount == 2 }

            let newer = DetectedFolderGroup(path: main + "/new", repoCount: 1)
            let older = DetectedFolderGroup(path: main + "/old", repoCount: 3)
            h.scanner.answer(1, with: .scanned([newer], complete: true))
            let model = h.model
            try await waitUntil("newer scan applied") { model.finishedScans == 1 }
            h.scanner.answer(0, with: .scanned([older], complete: true))
            try await waitUntil("older scan back") { model.finishedScans == 2 }
            #expect(model.workspace.state.groups.compactMap(\.folderPath) == [newer.path])
        }
    }

    @Test("the settings preview scan never changes the groups")
    func previewNotApplied() async throws {
        try await withHarness { h in
            let main = ProjectPath.standardize(try h.folder("code").path)
            h.scanner.setImmediate(.scanned([DetectedFolderGroup(path: main + "/shop", repoCount: 2)], complete: true))
            let result = await h.model.previewScan(mainFolder: main)
            #expect(result == .scanned([DetectedFolderGroup(path: main + "/shop", repoCount: 2)], complete: true))
            #expect(h.model.workspace.state.groups.isEmpty)
            #expect(DetectedGroupRow.rows(
                [DetectedFolderGroup(path: main + "/work/shop", repoCount: 2)], mainFolder: main, mode: .folderName
            ) == [DetectedGroupRow(path: main + "/work/shop", name: "shop", relativePath: "work/shop", repoCount: 2)])
        }
    }

    // MARK: Settings

    @Test("settings Save applies the draft and the usage switches; Cancel discards it")
    func settingsSaveAndCancel() async throws {
        try await withHarness { h in
            let summary = SessionSummary(
                token: "t", name: "n", projectPath: "/p", status: .done, isLive: false, tokens: 1200, cost: 2.5,
                statusSince: Date()
            )
            #expect(h.model.visibleUsage(of: summary) == (1200, nil))

            h.model.openSettings()
            #expect(h.model.sheet == .settings)
            var draft = h.model.workspace.state.settings
            draft.showTokens = false
            draft.notifications.sound = false
            draft.acceptFirstClick = false
            h.model.closeSheet()
            #expect(h.model.workspace.state.settings == AppSettings())
            #expect(h.model.acceptsFirstClick)

            h.model.openSettings()
            draft.showTokens = true
            draft.showCost = true
            draft.independentRoot = h.root.appendingPathComponent("solo").path
            h.model.saveSettings(draft)
            h.model.closeSheet()
            let saved = h.model.workspace.state.settings
            #expect(saved.notifications.sound == false)
            #expect(saved.showCost)
            #expect(!h.model.acceptsFirstClick)
            #expect(saved.independentRoot == ProjectPath.standardize(h.root.appendingPathComponent("solo").path))
            #expect(h.model.visibleUsage(of: summary) == (1200, 2.5))
            #expect(h.scanner.requests.isEmpty)

            draft.showTokens = false
            h.model.saveSettings(draft)
            #expect(h.model.visibleUsage(of: summary) == (nil, nil))
        }
    }

    @Test("the terminal tint is saved, survives a restart and is clamped to the maximum strength")
    func terminalTintSetting() async throws {
        try await withHarness { h in
            #expect(h.model.workspace.state.settings.terminalTint == TerminalTint.defaultStrength)
            var draft = h.model.workspace.state.settings
            draft.terminalTint = 0.03
            h.model.saveSettings(draft)
            #expect(h.model.workspace.state.settings.terminalTint == 0.03)
            let restarted = try await h.restart()
            #expect(restarted.workspace.state.settings.terminalTint == 0.03)

            draft.terminalTint = 0.9
            restarted.saveSettings(draft)
            #expect(restarted.workspace.state.settings.terminalTint == TerminalTint.maxStrength)
        }
    }

    @Test("removing the main folder while detecting switches to manual and turns folder groups manual")
    func removeMainFolder() async throws {
        try await withHarness { h in
            let (_, groups) = try await detect(h, groups: ["shop", "tools"])
            #expect(groups.count == 2)
            var draft = h.model.workspace.state.settings
            draft.mainFolder = nil
            h.model.saveSettings(draft)
            let state = h.model.workspace.state
            #expect(state.settings.groupMode == .manual)
            #expect(state.settings.mainFolder == nil)
            #expect(state.groups.count == 2)
            #expect(state.groups.allSatisfy { !$0.isFolderGroup })
        }
    }

    @Test("every Save in detection mode scans again; a scan runs at start in detection mode")
    func scanOnSaveAndStart() async throws {
        let store = MemoryWorkspaceStore()
        try await withHarness(store: store) { h in
            let (main, _) = try await detect(h, groups: ["shop"])
            let draft = h.model.workspace.state.settings
            h.model.saveSettings(draft)
            let scanner = h.scanner
            try await waitUntil("second scan") { scanner.requests.count == 2 }
            _ = try await h.restart()
            try await waitUntil("scan at start") { scanner.requests.count == 3 }
            #expect(scanner.requests == [main, main, main])
        }
    }

    // MARK: Modal state

    @Test("Cmd+O, Cmd+N, Cmd+, and the plus menu are disabled while a sheet, rename, confirmation or panel is open")
    func commandsDisabledWhileModal() async throws {
        try await withHarness { h in
            #expect(h.model.canOpenStartCommands)
            h.model.openSettings()
            #expect(h.model.isModalActive)
            #expect(!h.model.canOpenStartCommands)
            h.model.openIndependent()
            h.model.openNewProject()
            #expect(h.model.sheet == .settings)
            h.model.closeSheet()

            let token = try await h.newSession("a")
            h.model.requestRename(.session(token))
            #expect(!h.model.canOpenStartCommands)
            h.model.openSettings()
            #expect(h.model.sheet == nil)
            h.model.cancelRename()

            h.model.openNewProject()
            let sheet = try #require(h.model.newProject)
            h.picker.holds = true
            let panel = Task { await sheet.chooseOtherFolder() }
            try await waitUntil("panel open") { h.model.isPickingFolder }
            h.model.closeSheet()
            #expect(h.model.sheet == .newProject)
            h.picker.release()
            await panel.value
            h.model.closeSheet()
            #expect(h.model.newProject == nil)
            #expect(!h.model.isModalActive)
            #expect(h.model.canOpenStartCommands)
        }
    }
}
