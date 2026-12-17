import Foundation
import StellwerkCore
import Testing

@Suite struct WorktreePlannerTests {
    private func location(
        toplevel: String = "/example/projects/app", repoRoot: String = "/example/projects/app", hasCommit: Bool = true
    ) -> GitLocation {
        GitLocation(toplevel: toplevel, gitDir: repoRoot + "/.git", commonDir: repoRoot + "/.git", prefix: "",
                    branch: "main", hasCommit: hasCommit, repoRoot: repoRoot, emptyTree: GitLocatorTests.sha1EmptyTree)
    }

    private func plan(
        _ sessionName: String,
        requested: String? = nil,
        location: GitLocation? = nil,
        home: String = "/example/home",
        paths: Set<String> = [],
        branches: Set<String> = []
    ) -> Result<WorktreePlan, WorktreePlanError> {
        WorktreePlanner.plan(
            sessionName: sessionName, requested: requested, location: location ?? self.location(), home: home,
            pathExists: { paths.contains($0) }, branchExists: { branches.contains($0) }
        )
    }

    @Test func slugRules() {
        #expect(WorktreePlanner.slug("Fix: Payment API (v2)!") == "fix-payment-api-v2")
        #expect(WorktreePlanner.slug("  Prüfung der Grösse  ") == "prufung-der-grosse")
        #expect(WorktreePlanner.slug("---") == "")
        #expect(WorktreePlanner.slug(String(repeating: "ab", count: 30)) == String(repeating: "ab", count: 20))
        #expect(WorktreePlanner.slug(String(repeating: "a", count: 39) + " b") == String(repeating: "a", count: 39))
    }

    @Test func pathAndBranchFromTheSessionName() {
        #expect(plan("Fix: Payment API (v2)!") == .success(WorktreePlan(
            name: "fix-payment-api-v2", path: "/example/projects/app.worktrees/fix-payment-api-v2",
            branch: "stellwerk/fix-payment-api-v2"
        )))
    }

    @Test func emptyNameFallsBackToSessionAndRequestedNameWins() {
        #expect(plan("!!!") == .success(WorktreePlan(name: "session", path: "/example/projects/app.worktrees/session",
                                                    branch: "stellwerk/session")))
        #expect(plan("Long name", requested: "Quick Fix") == .success(WorktreePlan(
            name: "quick-fix", path: "/example/projects/app.worktrees/quick-fix", branch: "stellwerk/quick-fix"
        )))
        #expect(plan("Long name", requested: " ") == .success(WorktreePlan(
            name: "long-name", path: "/example/projects/app.worktrees/long-name", branch: "stellwerk/long-name"
        )))
    }

    @Test func suffixesSkipTakenPathsAndBranches() {
        let container = "/example/projects/app.worktrees/"
        let pathTaken = plan("fix", paths: [container + "fix"])
        let branchTaken = plan("fix", branches: ["stellwerk/fix"])
        let both = plan("fix", paths: [container + "fix"], branches: ["stellwerk/fix-2"])

        #expect(pathTaken == .success(WorktreePlan(name: "fix-2", path: container + "fix-2", branch: "stellwerk/fix-2")))
        #expect(branchTaken == .success(WorktreePlan(name: "fix-2", path: container + "fix-2", branch: "stellwerk/fix-2")))
        #expect(both == .success(WorktreePlan(name: "fix-3", path: container + "fix-3", branch: "stellwerk/fix-3")))
    }

    @Test func suffixKeepsTheNameWithinTheCap() throws {
        let long = String(repeating: "a", count: 40)
        let result = try plan(long, paths: ["/example/projects/app.worktrees/" + long]).get()

        #expect(result.name == String(repeating: "a", count: 38) + "-2")
    }

    @Test func sessionInALinkedWorktreeUsesTheMainWorktreesParent() {
        let linked = location(toplevel: "/example/projects/app.worktrees/other", repoRoot: "/example/projects/app")

        #expect(plan("next", location: linked) == .success(WorktreePlan(
            name: "next", path: "/example/projects/app.worktrees/next", branch: "stellwerk/next"
        )))
    }

    @Test func refusals() {
        #expect(plan("x", branches: ["stellwerk"]) == .failure(.stellwerkBranchExists))
        #expect(plan("x", location: location(toplevel: "/example/home", repoRoot: "/example/home"))
            == .failure(.repoRootIsHomeOrRoot))
        #expect(plan("x", location: location(toplevel: "/", repoRoot: "/")) == .failure(.repoRootIsHomeOrRoot))
        #expect(plan("x", location: location(hasCommit: false)) == .failure(.noCommit))
    }
}

@Suite struct WorktreeCreatorTests {
    private func makeRepo(_ fixture: GitFixture) throws {
        try fixture.initRepo("app")
        try fixture.write("app/src/lib/a.txt", "a\n")
        try fixture.commitAll("app")
        try fixture.write("app/local/untracked.txt", "only here\n")
    }

    private func plan(_ fixture: GitFixture, _ location: GitLocation, _ name: String) throws -> WorktreePlan {
        let creator = WorktreeCreator(git: fixture.tool)
        return try WorktreePlanner.plan(
            sessionName: name, requested: nil, location: location, home: fixture.home,
            pathExists: { FileManager.default.fileExists(atPath: $0) },
            branchExists: { creator.branchExists($0, location: location) }
        ).get()
    }

    @Test func createsTheWorktreeAndMapsTheSubfolder() throws {
        let fixture = try GitFixture()
        try makeRepo(fixture)
        let location = try fixture.locate("app/src/lib")
        let creator = WorktreeCreator(git: fixture.tool)
        let planned = try plan(fixture, location, "Fix it")

        let folder = creator.create(plan: planned, location: location)

        #expect(planned.path == fixture.path("app.worktrees/fix-it"))
        #expect(folder == .success(fixture.path("app.worktrees/fix-it/src/lib")))
        #expect(fixture.exists(fixture.path("app.worktrees/fix-it/src/lib/a.txt")))
        #expect(try fixture.git(["rev-parse", "--abbrev-ref", "HEAD"], in: "app.worktrees/fix-it") == "stellwerk/fix-it")
        #expect(creator.branchExists("stellwerk/fix-it", location: location))
        #expect(!creator.branchExists("stellwerk/other", location: location))
        #expect(try plan(fixture, location, "Fix it").name == "fix-it-2")
    }

    @Test func missingSubfolderGivesTheWorktreeRoot() throws {
        let fixture = try GitFixture()
        try makeRepo(fixture)
        let location = try fixture.locate("app/local")
        let planned = try plan(fixture, location, "move")

        let folder = WorktreeCreator(git: fixture.tool).create(plan: planned, location: location)

        #expect(location.prefix == "local/")
        #expect(folder == .success(fixture.path("app.worktrees/move")))
    }

    @Test func takenBranchReturnsGitsMessage() throws {
        let fixture = try GitFixture()
        try makeRepo(fixture)
        try fixture.git(["branch", "stellwerk/taken"], in: "app")
        let location = try fixture.locate("app")
        let plan = WorktreePlan(name: "taken", path: fixture.path("app.worktrees/taken"), branch: "stellwerk/taken")

        let result = WorktreeCreator(git: fixture.tool).create(plan: plan, location: location)

        guard case .failure(let failure) = result else {
            Issue.record("expected a failure, got \(result)")
            return
        }
        #expect(failure.message?.contains("stellwerk/taken") == true)
        #expect(failure.branchLeftBehind == "stellwerk/taken")
        #expect(failure.folderLeftBehind == nil)
    }
}
