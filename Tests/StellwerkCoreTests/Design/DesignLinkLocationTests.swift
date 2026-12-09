import Foundation
import StellwerkCore
import Testing

@Suite struct DesignLinkLocationTests {
    private func location(_ fixture: GitFixture, _ folder: String) -> DesignLinkLocation? {
        let path = fixture.path(folder)
        return DesignLink.location(
            folder: path, located: GitLocator.locate(folder: path, git: .ready(fixture.tool)), gitEntryAbove: true
        )
    }

    private func repoWithCommit(_ fixture: GitFixture, _ folder: String) throws {
        try fixture.initRepo(folder)
        try fixture.write(folder + "/src/a.txt", "a\n")
        try fixture.commitAll(folder)
    }

    @Test func subfolderOfTheMainCheckoutUsesItsToplevel() throws {
        let fixture = try GitFixture()
        try repoWithCommit(fixture, "app")

        #expect(location(fixture, "app/src") == DesignLinkLocation(
            root: fixture.path("app"), excludeFile: fixture.path("app/.git/info/exclude")
        ))
    }

    @Test func linkedWorktreeAndItsSubfolderUseTheMainCheckout() throws {
        let fixture = try GitFixture()
        try repoWithCommit(fixture, "app")
        try fixture.git(["worktree", "add", "-q", "-b", "feature", "../app-feature"], in: "app")

        let expected = DesignLinkLocation(root: fixture.path("app"), excludeFile: fixture.path("app/.git/info/exclude"))
        #expect(location(fixture, "app-feature") == expected)
        #expect(location(fixture, "app-feature/src") == expected)
        #expect(location(fixture, "app") == expected)
    }

    @Test func separateGitDirUsesTheToplevel() throws {
        let fixture = try GitFixture()
        for folder in ["app", "store"] {
            try FileManager.default.createDirectory(atPath: fixture.path(folder), withIntermediateDirectories: true)
        }
        try fixture.git(["init", "-q", "-b", "main", "--separate-git-dir", fixture.path("store/app.git")], in: "app")
        try fixture.write("app/src/a.txt", "a\n")
        try fixture.commitAll("app")

        #expect(location(fixture, "app/src") == DesignLinkLocation(
            root: fixture.path("app"), excludeFile: fixture.path("store/app.git/info/exclude")
        ))
    }

    @Test func worktreeOfABareRepoUsesItsOwnToplevel() throws {
        let fixture = try GitFixture()
        try repoWithCommit(fixture, "app")
        try fixture.git(["clone", "-q", "--bare", fixture.path("app"), fixture.path("bare.git")], in: "")
        try fixture.git(["worktree", "add", "-q", "-b", "one", "../one"], in: "bare.git")
        try fixture.git(["worktree", "add", "-q", "-b", "two", "../two"], in: "bare.git")

        #expect(location(fixture, "one/src") == DesignLinkLocation(
            root: fixture.path("one"), excludeFile: fixture.path("bare.git/info/exclude")
        ))
        #expect(location(fixture, "two") == DesignLinkLocation(
            root: fixture.path("two"), excludeFile: fixture.path("bare.git/info/exclude")
        ))
    }

    @Test func submoduleUsesItsToplevelWithTheExcludeInItsModuleDir() throws {
        let fixture = try GitFixture()
        try repoWithCommit(fixture, "lib")
        try repoWithCommit(fixture, "app")
        try fixture.git(
            ["-c", "protocol.file.allow=always", "submodule", "add", "-q", fixture.path("lib"), "vendor/lib"], in: "app"
        )
        try fixture.commitAll("app")

        #expect(location(fixture, "app/vendor/lib/src") == DesignLinkLocation(
            root: fixture.path("app/vendor/lib"), excludeFile: fixture.path("app/.git/modules/vendor/lib/info/exclude")
        ))
    }

    @Test func symlinkedPathGivesTheSameRoot() throws {
        let fixture = try GitFixture()
        try repoWithCommit(fixture, "app")
        try FileManager.default.createSymbolicLink(atPath: fixture.path("alias"), withDestinationPath: fixture.path("app"))
        try FileManager.default.createDirectory(atPath: fixture.path("plain"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            atPath: fixture.path("plain-alias"), withDestinationPath: fixture.path("plain")
        )

        #expect(location(fixture, "alias/src") == DesignLinkLocation(
            root: fixture.path("app"), excludeFile: fixture.path("app/.git/info/exclude")
        ))
        let outside = DesignLink.location(
            folder: fixture.path("plain-alias"), located: .notRepository, gitEntryAbove: false
        )
        #expect(outside?.root == fixture.path("plain"))
        #expect(outside?.excludeFile == nil)
    }

    @Test func folderOutsideGitIsItsOwnRootWithoutExclude() throws {
        let fixture = try GitFixture()
        try FileManager.default.createDirectory(atPath: fixture.path("notes"), withIntermediateDirectories: true)

        #expect(location(fixture, "notes") == DesignLinkLocation(root: fixture.path("notes"), excludeFile: nil))
    }

    @Test(arguments: [
        GitLocateResult.refused("fatal: detected dubious ownership"),
        .gitTooOld(version: "2.39.0"),
        .gitUnavailable,
    ])
    func unusableGitWithAGitEntryAboveHasNoLinkFolder(result: GitLocateResult) {
        #expect(DesignLink.location(folder: "/work/app", located: result, gitEntryAbove: true) == nil)
    }

    @Test(arguments: [GitLocateResult.refused("fatal: detected dubious ownership"), .gitTooOld(version: "2.39.0")])
    func refusedOrTooOldHasNoLinkFolderEvenWithoutAGitEntry(result: GitLocateResult) {
        #expect(DesignLink.location(folder: "/work/app", located: result, gitEntryAbove: false) == nil)
    }

    @Test func gitUnavailableWithoutAGitEntryAboveUsesTheFolder() {
        #expect(DesignLink.location(folder: "/work/notes/", located: .gitUnavailable, gitEntryAbove: false)
            == DesignLinkLocation(root: "/work/notes", excludeFile: nil))
    }

    @Test func notRepositoryUsesTheStandardizedFolder() {
        #expect(DesignLink.location(folder: "/work/notes/./x/..", located: .notRepository, gitEntryAbove: false)
            == DesignLinkLocation(root: "/work/notes", excludeFile: nil))
    }

    private static func gitLocation(toplevel: String, gitDir: String, commonDir: String) -> GitLocation {
        GitLocation(
            toplevel: toplevel, gitDir: gitDir, commonDir: commonDir, prefix: "", branch: "main", hasCommit: true,
            repoRoot: toplevel, emptyTree: "4b825dc642cb6eb9a060e54bf8d69288fbee4904"
        )
    }

    @Test func filtersInInfoAttributesStillGiveTheMainCheckout() {
        let linked = Self.gitLocation(toplevel: "/work/app-wt", gitDir: "/work/app/.git/worktrees/app-wt",
                                      commonDir: "/work/app/.git")

        let result = DesignLink.location(
            folder: "/work/app-wt", located: .filtersInInfoAttributes(linked), gitEntryAbove: true,
            entryExists: { $0 == "/work/app/.git/index" }
        )

        #expect(result == DesignLinkLocation(root: "/work/app", excludeFile: "/work/app/.git/info/exclude"))
    }

    @Test func linkedWorktreeOfABareRepoNamedDotGitUsesItsToplevel() {
        let linked = Self.gitLocation(toplevel: "/work/wt", gitDir: "/work/store/.git/worktrees/wt",
                                      commonDir: "/work/store/.git")

        let result = DesignLink.location(
            folder: "/work/wt", located: .repo(linked), gitEntryAbove: true, entryExists: { _ in false }
        )

        #expect(result == DesignLinkLocation(root: "/work/wt", excludeFile: "/work/store/.git/info/exclude"))
    }
}
