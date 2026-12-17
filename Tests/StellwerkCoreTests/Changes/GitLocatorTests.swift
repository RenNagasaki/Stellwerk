import Foundation
import StellwerkCore
import Testing

@Suite struct GitLocatorTests {
    static let sha1EmptyTree = "4b825dc642cb6eb9a060e54bf8d69288fbee4904"
    static let sha256EmptyTree = "6ef19b41225c5369f1c104d45d8d85efa9b057b53b14b4b9b939dd74decc5321"

    @Test func subfolderOfARepoWithACommit() throws {
        let fixture = try GitFixture()
        try fixture.initRepo("app")
        try fixture.write("app/src/lib/a.txt", "a\n")
        try fixture.commitAll("app")

        let location = try fixture.locate("app/src/lib")

        #expect(location == GitLocation(
            toplevel: fixture.path("app"), gitDir: fixture.path("app/.git"), commonDir: fixture.path("app/.git"),
            prefix: "src/lib/", branch: "main", hasCommit: true, repoRoot: fixture.path("app"),
            emptyTree: Self.sha1EmptyTree
        ))
    }

    @Test func unbornRepoHasABranchButNoCommit() throws {
        let fixture = try GitFixture()
        try fixture.initRepo("fresh")

        let location = try fixture.locate("fresh")

        #expect(location.branch == "main")
        #expect(location.hasCommit == false)
        #expect(location.prefix == "")
    }

    @Test func detachedHeadHasNoBranch() throws {
        let fixture = try GitFixture()
        try fixture.initRepo("app")
        try fixture.write("app/a.txt", "a\n")
        try fixture.commitAll("app")
        try fixture.git(["checkout", "-q", "--detach"], in: "app")

        let location = try fixture.locate("app")

        #expect(location.branch == nil)
        #expect(location.hasCommit)
    }

    @Test func linkedWorktreeNamesTheMainWorktreeAsRepoRoot() throws {
        let fixture = try GitFixture()
        try fixture.initRepo("app")
        try fixture.write("app/src/a.txt", "a\n")
        try fixture.commitAll("app")
        try fixture.git(["worktree", "add", "-q", "-b", "feature", fixture.path("app.worktrees/feature"), "HEAD"], in: "app")

        let location = try fixture.locate("app.worktrees/feature/src")

        #expect(location == GitLocation(
            toplevel: fixture.path("app.worktrees/feature"), gitDir: fixture.path("app/.git/worktrees/feature"),
            commonDir: fixture.path("app/.git"), prefix: "src/", branch: "feature", hasCommit: true,
            repoRoot: fixture.path("app"), emptyTree: Self.sha1EmptyTree
        ))
    }

    @Test func sha256RepoHasItsOwnEmptyTree() throws {
        let fixture = try GitFixture()
        try fixture.initRepo("modern", objectFormat: "sha256")

        #expect(try fixture.locate("modern").emptyTree == Self.sha256EmptyTree)
    }

    @Test func folderOutsideGitIsNotARepository() throws {
        let fixture = try GitFixture()
        try fixture.write("plain/notes.txt", "x\n")

        #expect(GitLocator.locate(folder: fixture.path("plain"), git: .ready(fixture.tool)) == .notRepository)
    }

    @Test func brokenGitFileIsRefusedWithGitsMessage() throws {
        let fixture = try GitFixture()
        try fixture.write("broken/.git", "gitdir: /nonexistent/stellwerk-missing\n")

        let result = GitLocator.locate(folder: fixture.path("broken"), git: .ready(fixture.tool))

        guard case .refused(let message) = result else {
            Issue.record("expected refused, got \(result)")
            return
        }
        #expect(message.hasPrefix("fatal:"))
    }

    @Test func missingOrOldGitIsReportedBeforeAnyCall() {
        #expect(GitLocator.locate(folder: "/", git: .unavailable) == .gitUnavailable)
        #expect(GitLocator.locate(folder: "/", git: .tooOld(version: "2.39.5")) == .gitTooOld(version: "2.39.5"))
    }

    @Test func filterInInfoAttributesIsReported() throws {
        let fixture = try GitFixture()
        try fixture.initRepo("app")
        try fixture.write("app/.git/info/attributes", "# comment filter=x\n*.bin -filter\n*.dat filter=probe\n")

        let result = GitLocator.locate(folder: fixture.path("app"), git: .ready(fixture.tool))

        guard case .filtersInInfoAttributes(let location) = result else {
            Issue.record("expected filtersInInfoAttributes, got \(result)")
            return
        }
        #expect(location.toplevel == fixture.path("app"))
    }

    @Test func infoAttributesWithoutFilterAreFine() throws {
        let fixture = try GitFixture()
        try fixture.initRepo("app")
        try fixture.write("app/.git/info/attributes", "# filter=lfs in a comment\n*.txt text eol=lf\n*.bin -filter\n")

        guard case .repo = GitLocator.locate(folder: fixture.path("app"), git: .ready(fixture.tool)) else {
            Issue.record("expected repo")
            return
        }
    }
}
