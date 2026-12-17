import AppKit
import Foundation
@testable import Stellwerk
import StellwerkCore
import Testing

@Suite("Design view: entry points, setting, removal and quit")
@MainActor
struct DesignViewTests {
    @Test("Design button, pane button and Show Design call the presenter with the session's link folder")
    func entryPointsShowTheLinkFolder() async throws {
        try await withHarness { h in
            let a = try await h.startLocated("a")
            let folder = try h.folder("a")
            let expected = DesignLinkLocation(root: folder.path, excludeFile: nil)
            #expect(h.model.designAvailability(of: a) == .available(expected))
            #expect(h.model.canShowDesign(a))
            #expect(h.model.canShowSelectedDesign)

            h.model.openDesign(a)
            h.model.showSelectedDesign()

            let shown = FakeDesignPresenter.Shown(
                location: expected, title: L10n.format("design.windowTitle", "a"), opening: .window
            )
            #expect(h.designPresenter.shown == [shown, shown])
            #expect(h.designPresenter.raises == 0)
        }
    }

    @Test("a main checkout session and a session in its linked worktree (real git) share one link folder")
    func worktreeSessionUsesTheMainCheckout() async throws {
        try await withHarness(gitRunner: SpawnCommandRunner()) { h in
            let repoFolder = try h.folder("repo")
            let repo = try TestRepo(repoFolder, files: ["README.md": "hello\n"])
            let worktree = h.root.appendingPathComponent("projects/wt", isDirectory: true)
            try repo.git(["worktree", "add", "-q", "-b", "wt", worktree.path])
            let main = try await h.startLocated("repo")
            let linked = try await h.startLocated("wt")

            let mainLocation = try #require(h.model.designAvailability(of: main).location)
            let worktreeLocation = try #require(h.model.designAvailability(of: linked).location)
            #expect(worktreeLocation == mainLocation)
            #expect(mainLocation.root == ProjectPath.standardize(repoFolder.path))
            #expect(mainLocation.excludeFile == ProjectPath.standardize(repoFolder.appendingPathComponent(".git/info/exclude").path))

            h.model.openDesign(linked)
            #expect(h.designPresenter.shown.map(\.location) == [mainLocation])
            #expect(h.designPresenter.shown.map(\.title) == [L10n.format("design.windowTitle", "repo")])
        }
    }

    @Test("the entry points are off while a sheet is open")
    func disabledWhileASheetIsOpen() async throws {
        try await withHarness { h in
            let a = try await h.startLocated("a")
            h.model.openSettings()
            #expect(!h.model.canShowDesign(a))
            #expect(!h.model.canShowSelectedDesign)

            h.model.openDesign(a)
            h.model.showSelectedDesign()
            #expect(h.designPresenter.shown == [])

            h.model.closeSheet()
            #expect(h.model.canShowSelectedDesign)
        }
    }

    @Test("the entry points are off while the folder is located, and the reason says so")
    func disabledWhileLocating() async throws {
        let git = FakeGitRunner()
        try await withHarness(gitRunner: git) { h in
            git.addRepo(try h.folder("a"))
            git.hold(locate: true)
            let a = try await h.newSession("a")
            #expect(h.model.designAvailability(of: a) == .locating)
            #expect(h.model.designAvailability(of: a).reason == L10n.string("design.unavailable.locating"))
            #expect(!h.model.canShowDesign(a))
            h.model.openDesign(a)
            #expect(h.designPresenter.shown == [])

            git.release()
            try await waitUntil("located") { h.model.designAvailability(of: a).location != nil }
            let root = ProjectPath.standardize(try h.folder("a").path)
            #expect(h.model.designAvailability(of: a) == .available(
                DesignLinkLocation(root: root, excludeFile: root + "/.git/info/exclude")
            ))
            #expect(h.model.designAvailability(of: a).reason == nil)
        }
    }

    @Test("refused, too old and missing git give no link folder inside a repo, each with its own reason")
    func unavailableReasons() {
        let folder = "/tmp/project"
        #expect(DesignAvailability.of(folder: folder, located: nil) { false } == .locating)
        #expect(DesignAvailability.of(folder: folder, located: .refused("dubious ownership")) { true } == .refused)
        #expect(DesignAvailability.of(folder: folder, located: .gitTooOld(version: "2.30.0")) { true } == .gitTooOld)
        #expect(DesignAvailability.of(folder: folder, located: .gitUnavailable) { true } == .gitUnavailable)
        #expect(DesignAvailability.of(folder: folder, located: .gitUnavailable) { false }
            == .available(DesignLinkLocation(root: folder, excludeFile: nil)))
        #expect(DesignAvailability.refused.reason == L10n.string("design.unavailable.refused"))
        #expect(DesignAvailability.gitTooOld.reason == L10n.string("design.unavailable.gitTooOld"))
        #expect(DesignAvailability.gitUnavailable.reason == L10n.string("design.unavailable.gitUnavailable"))
    }

    @Test("removal closes every design window first, then removes the store; the entry points are off meanwhile")
    func removalOrderAndDisabledEntryPoints() async throws {
        try await withHarness { h in
            let a = try await h.startLocated("a")
            h.designRemover.hold = true
            let removal = Task { await h.model.removeDesignData() }
            try await waitUntil("remover waits") { h.designRemover.isWaiting }
            #expect(h.model.isRemovingDesignData)
            #expect(!h.model.canShowDesign(a))
            #expect(!h.model.canShowSelectedDesign)
            h.model.openDesign(a)
            #expect(h.designPresenter.shown == [])

            h.designRemover.release()
            await removal.value
            #expect(h.designLog.events == ["closeAll", "remove"])
            #expect(h.model.designDataRemoval == .removed)
            #expect(!h.model.isRemovingDesignData)
            #expect(h.model.canShowDesign(a))
        }
    }

    @Test("removal reports failure when WebKit fails, and when a web view outlived the time limit nothing is removed")
    func removalFailures() async throws {
        try await withHarness { h in
            h.designRemover.result = false
            await h.model.removeDesignData()
            #expect(h.model.designDataRemoval == .failed)
            #expect(h.designLog.events == ["closeAll", "remove"])

            h.designRemover.result = true
            h.designPresenter.releasesWebViews = false
            await h.model.removeDesignData()
            #expect(h.model.designDataRemoval == .failed)
            #expect(h.designLog.events == ["closeAll", "remove", "closeAll"])
            #expect(DesignSettingsSection.text(.failed) == L10n.string("settings.designRemoveFailed"))
        }
    }

    @Test("the removal result shows until the settings sheet closes")
    func removalResultClearsWithTheSheet() async throws {
        try await withHarness { h in
            h.model.openSettings()
            await h.model.removeDesignData()
            #expect(h.model.designDataRemoval == .removed)
            h.model.closeSheet()
            #expect(h.model.designDataRemoval == nil)
        }
    }

    @Test("the tab setting reaches the presenter after Save; Cancel keeps windows")
    func openingFollowsSavedSetting() async throws {
        try await withHarness { h in
            let a = try await h.startLocated("a")
            h.model.openSettings()
            h.model.closeSheet()
            h.model.openDesign(a)
            #expect(h.designPresenter.shown.map(\.opening) == [.window])

            h.model.openSettings()
            var draft = h.model.workspace.state.settings
            draft.designOpening = .tab
            h.model.saveSettings(draft)
            h.model.closeSheet()
            h.model.openDesign(a)
            #expect(h.designPresenter.shown.map(\.opening) == [.window, .tab])
            #expect(h.designPresenter.openings == [.tab])
            #expect(h.model.workspace.state.settings.designOpening == .tab)
        }
    }

    @Test("main window commands bring the main window forward; Show Design does not")
    func mainWindowCommandsRaiseTheMainWindow() async throws {
        try await withHarness { h in
            let a = try await h.startLocated("a")
            h.model.openSettings()
            #expect(h.designPresenter.raises == 1)
            h.model.closeSheet()
            h.model.focusSessionList()
            h.model.setArrangement(.overview)
            h.model.toggleLeftSidebar()
            #expect(h.designPresenter.raises == 4)

            h.model.openDesign(a)
            #expect(h.designPresenter.raises == 4)
        }
    }

    @Test("Next and Previous Session are off while a design is key; Reload and Open in Browser act on it")
    func sessionSwitchingOffWhileADesignIsKey() async throws {
        try await withHarness { h in
            let a = try await h.startLocated("a")
            #expect(h.model.canSwitchSessions)
            #expect(!h.model.isDesignKey)

            h.designPresenter.keyLocation = h.model.designAvailability(of: a).location
            #expect(!h.model.canSwitchSessions)
            #expect(h.model.isDesignKey)
            h.model.reloadDesign()
            h.model.openDesignInBrowser()
            #expect(h.designLog.events == ["reloadKey", "openKeyInBrowser"])
        }
    }

    @Test("Ctrl+Tab and Ctrl+Shift+Tab switch sessions only in the main window")
    func sessionSwitchKeysOnlyInTheMainWindow() {
        let tab: UInt16 = 48
        let main = AppDelegate.mainWindowIdentifier
        #expect(SessionSwitchKey.step(keyCode: tab, flags: [.control], in: main) == .next)
        #expect(SessionSwitchKey.step(keyCode: tab, flags: [.control, .shift], in: main) == .previous)
        #expect(SessionSwitchKey.step(keyCode: tab, flags: [.control], in: DesignWindows.windowIdentifier) == nil)
        #expect(SessionSwitchKey.step(keyCode: tab, flags: [.control, .shift], in: DesignWindows.windowIdentifier) == nil)
        #expect(SessionSwitchKey.step(keyCode: tab, flags: [.control], in: nil) == nil)
        #expect(SessionSwitchKey.step(keyCode: tab, flags: [.control, .command], in: main) == nil)
    }

    @Test("a confirmed main window close closes the design windows, then quits; a declined one does nothing")
    func mainWindowCloseQuits() {
        let log = DesignEventLog()
        let presenter = FakeDesignPresenter(log: log)
        var answer = false
        let quit = DesignQuit(
            confirm: {
                log.append("confirm")
                return answer
            },
            terminate: { log.append("terminate") },
            presenter: presenter
        )

        #expect(!quit.mainWindowShouldClose())
        #expect(log.events == ["confirm"])

        answer = true
        #expect(!quit.mainWindowShouldClose())
        #expect(log.events == ["confirm", "confirm", "closeAllNow", "terminate"])

        #expect(quit.shouldTerminate())
        #expect(log.events == ["confirm", "confirm", "closeAllNow", "terminate", "closeAllNow"])
    }

    @Test("a declined quit asks again next time and closes nothing")
    func declinedQuit() {
        let log = DesignEventLog()
        var answers = [false, true]
        let quit = DesignQuit(
            confirm: {
                log.append("confirm")
                return answers.removeFirst()
            },
            terminate: { log.append("terminate") },
            presenter: FakeDesignPresenter(log: log)
        )
        #expect(!quit.shouldTerminate())
        #expect(quit.shouldTerminate())
        #expect(log.events == ["confirm", "confirm", "closeAllNow"])
    }

    @Test("load errors map to own texts; cancelled loads show nothing")
    func loadProblems() {
        #expect(DesignLoadProblem(domain: NSURLErrorDomain, code: NSURLErrorCancelled) == nil)
        #expect(DesignLoadProblem(domain: "WebKitErrorDomain", code: 102) == nil)
        #expect(DesignLoadProblem(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet) == .offline)
        #expect(DesignLoadProblem(domain: NSURLErrorDomain, code: NSURLErrorTimedOut) == .timedOut)
        #expect(DesignLoadProblem(domain: NSURLErrorDomain, code: NSURLErrorCannotFindHost) == .unreachable)
        #expect(DesignLoadProblem(domain: NSURLErrorDomain, code: NSURLErrorServerCertificateUntrusted) == .insecure)
        #expect(DesignLoadProblem(domain: NSURLErrorDomain, code: NSURLErrorBadServerResponse) == .other)
        #expect(DesignLoadProblem(domain: "WebKitErrorDomain", code: 101) == .other)
        #expect(DesignLoadProblem.offline.text == L10n.string("design.load.offline"))
    }
}

@Suite("Design window content: link entry, invalid link, browser and Finder")
@MainActor
struct DesignPageTests {
    private static let link = "https://claude.ai/artifact/abc"

    private func withFolder(_ body: (URL) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("stw-design-" + String(UUID().uuidString.prefix(8)), isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try body(folder)
    }

    private func page(_ folder: URL, opener: FakeURLOpener, excludeFile: String? = nil) -> DesignPage {
        DesignPage(
            location: DesignLinkLocation(root: folder.path, excludeFile: excludeFile),
            urlOpener: opener, registry: DesignWebViewRegistry(), homeDirectory: "/Users/example"
        )
    }

    @Test("an invalid link writes nothing and shows the error")
    func invalidEntry() throws {
        try withFolder { folder in
            let page = page(folder, opener: FakeURLOpener())
            #expect(page.link == .none)
            page.entry = "https://claude.ai/design/abc"
            page.linkEntry()
            #expect(page.linkError == .invalidURL)
            #expect(DesignPage.text(.invalidURL) == L10n.string("design.link.invalidURL"))
            #expect(page.link == .none)
            #expect(page.loadRequest == 0)
            #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent(".claude").path))
        }
    }

    @Test("a valid link is written and loads; Open in Browser goes through URLOpening")
    func validEntryAndBrowser() throws {
        try withFolder { folder in
            let opener = FakeURLOpener()
            let page = page(folder, opener: opener)
            page.openInBrowser()
            #expect(opener.opened == [])

            page.entry = "  \(Self.link)\n"
            page.linkEntry()
            let url = try #require(URL(string: Self.link))
            #expect(page.link == .linked(url))
            #expect(page.linkError == nil)
            #expect(page.loadRequest == 1)
            let written = try String(contentsOf: folder.appendingPathComponent(".claude/design.json"), encoding: .utf8)
            #expect(written == "{\"url\": \"\(Self.link)\"}\n")

            page.openInBrowser()
            #expect(opener.opened == [url])
            page.reload()
            #expect(page.loadRequest == 2)
        }
    }

    @Test("an existing link is never replaced but shown; a missing folder reports its error")
    func existingFileAndMissingFolder() throws {
        try withFolder { folder in
            let page = page(folder, opener: FakeURLOpener())
            let claude = folder.appendingPathComponent(".claude", isDirectory: true)
            try FileManager.default.createDirectory(at: claude, withIntermediateDirectories: true)
            let existing = "{\"url\": \"https://claude.ai/artifact/other\"}\n"
            try existing.write(to: claude.appendingPathComponent("design.json"), atomically: true, encoding: .utf8)

            page.entry = Self.link
            page.linkEntry()
            #expect(page.link == .linked(try #require(URL(string: "https://claude.ai/artifact/other"))))
            #expect(try String(contentsOf: claude.appendingPathComponent("design.json"), encoding: .utf8) == existing)

            let gone = self.page(folder.appendingPathComponent("gone"), opener: FakeURLOpener())
            gone.entry = Self.link
            gone.linkEntry()
            #expect(gone.linkError == .failed(.folderMissing))
            #expect(DesignPage.text(.failed(.folderMissing)) == L10n.string("design.link.folderMissing"))
        }
    }

    @Test("an invalid file names its problem and offers Show in Finder through URLOpening; Reload reads again")
    func invalidFileAndReload() throws {
        try withFolder { folder in
            let claude = folder.appendingPathComponent(".claude", isDirectory: true)
            try FileManager.default.createDirectory(at: claude, withIntermediateDirectories: true)
            let file = claude.appendingPathComponent("design.json")
            try "{\"slug\": \"x\"}".write(to: file, atomically: true, encoding: .utf8)
            let opener = FakeURLOpener()
            let page = page(folder, opener: opener)
            #expect(page.link == .invalid(.missingURL))
            #expect(DesignPage.text(.missingURL) == L10n.string("design.invalid.missingURL"))

            page.showInFinder()
            #expect(opener.revealed == [URL(fileURLWithPath: page.location.linkFile)])

            try FileManager.default.removeItem(at: file)
            page.reload()
            #expect(page.link == .none)
            #expect(page.loadRequest == 0)
        }
    }

    @Test("the hint names the exclude line only inside git")
    func linkHint() throws {
        try withFolder { folder in
            let root = PathDisplay.abbreviate(ProjectPath.standardize(folder.path), home: "/Users/example")
            #expect(page(folder, opener: FakeURLOpener()).linkHint == L10n.format("design.empty.hintNoGit", root))
            #expect(page(folder, opener: FakeURLOpener(), excludeFile: "/tmp/x/.git/info/exclude").linkHint
                == L10n.format("design.empty.hintGit", root))
        }
    }
}

@Suite("Design windows with plain content", .serialized)
@MainActor
struct DesignWindowsTests {
    private func withFixture(_ body: (DesignWindowsFixture) async throws -> Void) async rethrows {
        let fixture = DesignWindowsFixture()
        defer { fixture.tearDown() }
        try await body(fixture)
    }

    @Test("one window per root, never restorable; a second show focuses it; closeAll empties the map")
    func oneWindowPerRoot() async throws {
        try await withFixture { f in
            f.show("a", .window)
            let a = try #require(f.window("a"))
            #expect(!a.isRestorable)
            #expect(a.isReleasedWhenClosed == false)
            #expect(a.identifier == DesignWindows.windowIdentifier)
            #expect(a.title == "a - Design")
            #expect(a.subtitle == "/tmp/stellwerk-design-test/a")
            #expect(f.activated == [a])

            f.show("a", .window)
            f.show("b", .window)
            #expect(f.contents.count == 2)
            #expect(f.windows.openRoots == [f.location("a").root, f.location("b").root])
            #expect(f.activated.count == 3)
            #expect(f.activated[1] === a)

            #expect(await f.windows.closeAll())
            #expect(f.windows.openRoots == [])
            #expect(f.contents.map(\.closes) == [1, 1])
            #expect(f.sleeps == 0)
        }
    }

    @Test("closing a design and showing it again gives one new window")
    func closeAndShowAgain() async throws {
        try await withFixture { f in
            f.show("a", .window)
            let first = try #require(f.window("a"))
            first.close()
            #expect(f.windows.openRoots == [])
            #expect(f.content("a")?.closes == 1)

            f.show("a", .window)
            let second = try #require(f.window("a"))
            #expect(second !== first)
            #expect(f.windows.openRoots == [f.location("a").root])
            #expect(f.contents.count == 2)
        }
    }

    @Test("closeAll gives up after 2 s while a web view is still alive")
    func closeAllTimeLimit() async throws {
        try await withFixture { f in
            f.show("a", .window)
            f.liveWebViews = 1
            #expect(await f.windows.closeAll() == false)
            #expect(f.sleeps == 20)
            #expect(f.windows.openRoots == [])
        }
    }

    @Test("with the setting off a design is its own window outside the main window's tab group")
    func windowModeStaysOutOfTheGroup() async throws {
        try await withFixture { f in
            f.show("a", .window)
            let a = try #require(f.window("a"))
            #expect(a.tabbingMode == .disallowed)
            #expect(!(f.main.tabbedWindows ?? []).contains(a))
            #expect(f.main.tabbingMode == .disallowed)
        }
    }

    @Test("with the setting on a design is a selected tab next to the Sessions tab; a second show adds nothing")
    func tabModeJoinsTheMainWindow() async throws {
        try await withFixture { f in
            f.show("a", .tab)
            let a = try #require(f.window("a"))
            let tabs = try #require(f.main.tabbedWindows)
            #expect(tabs.count == 2)
            #expect(tabs.contains(f.main) && tabs.contains(a))
            #expect(f.main.tab.title == L10n.string("design.sessionsTab"))
            #expect(f.main.title == "Stellwerk")
            #expect(f.main.tabGroup?.selectedWindow === a)
            #expect(a.tabbingMode == .preferred)

            f.main.tabGroup?.selectedWindow = f.main
            f.show("a", .tab)
            #expect(f.main.tabbedWindows?.count == 2)
            #expect(f.main.tabGroup?.selectedWindow === a)
            #expect(f.contents.count == 1)
        }
    }

    @Test("a tab moved into its own window stays there when shown again")
    func movedTabStaysOut() async throws {
        try await withFixture { f in
            f.show("a", .tab)
            f.show("b", .tab)
            let a = try #require(f.window("a"))
            a.moveTabToNewWindow(nil)
            #expect(!(f.main.tabbedWindows ?? []).contains(a))

            f.show("a", .tab)
            #expect(!(f.main.tabbedWindows ?? []).contains(a))
            #expect(f.activated.last === a)
            #expect(f.contents.count == 2)
        }
    }

    @Test("changing the setting leaves open designs where they are; off with no design tab leaves tab mode")
    func settingChangeMovesNothing() async throws {
        try await withFixture { f in
            f.show("a", .tab)
            let a = try #require(f.window("a"))
            f.windows.openingChanged(to: .window)
            #expect(f.main.tabbedWindows?.contains(a) == true)
            #expect(f.main.tabbingMode == .preferred)

            f.show("b", .window)
            let b = try #require(f.window("b"))
            #expect(!(f.main.tabbedWindows ?? []).contains(b))
            f.windows.openingChanged(to: .tab)
            #expect(b.tabbingMode == .disallowed)

            a.close()
            f.windows.openingChanged(to: .window)
            #expect(f.main.tabbingMode == .disallowed)
        }
    }

    @Test("Reload and Open in Browser act on the key design; raising the main window selects the Sessions tab")
    func keyDesignAndRaise() async throws {
        try await withFixture { f in
            f.show("a", .tab)
            f.show("b", .window)
            let a = try #require(f.window("a"))
            let b = try #require(f.window("b"))
            #expect(f.windows.keyLocation == nil)
            f.windows.reloadKey()
            #expect(f.contents.map(\.reloads) == [0, 0])

            f.becomeKey(b)
            #expect(f.windows.keyLocation == f.location("b"))
            f.windows.reloadKey()
            f.windows.openKeyInBrowser()
            #expect(f.content("b")?.reloads == 1)
            #expect(f.content("b")?.browserOpens == 1)
            #expect(f.content("a")?.reloads == 0)
            f.resignKey(b)
            #expect(f.windows.keyLocation == nil)

            f.becomeKey(a)
            #expect(f.main.tabGroup?.selectedWindow === a)
            f.windows.raiseMainWindow()
            #expect(f.main.tabGroup?.selectedWindow === f.main)
            #expect(f.activated.last === f.main)
            a.close()
            #expect(f.windows.keyLocation == nil)
        }
    }

    @Test("with a design tab in front a waiting session still notifies; Settings selects the Sessions tab first")
    func designTabInFrontStillNotifies() async throws {
        try await withFixture { f in
            let activity = ApplicationActivity(appIsActive: { true }, mainWindow: { f.main })
            try await withHarness(designPresenter: f.windows, appActivity: activity) { h in
                let a = try await h.startLocated("a")
                var settings = h.model.workspace.state.settings
                settings.designOpening = .tab
                h.model.saveSettings(settings)
                h.model.openDesign(a)
                let design = try #require(f.windows.window(for: try h.folder("a").path))
                #expect(f.main.tabGroup?.selectedWindow === design)
                #expect(!ApplicationActivity.isSelectedTab(f.main))
                #expect(!activity.isActive)

                h.waitPermission(a)
                #expect(h.notifier.delivered.map(\.id) == [AttentionNotification.waitingID(a)])

                h.model.openSettings()
                #expect(f.main.tabGroup?.selectedWindow === f.main)
                #expect(ApplicationActivity.isSelectedTab(f.main))
                #expect(h.model.sheet == .settings)
            }
        }
    }
}
