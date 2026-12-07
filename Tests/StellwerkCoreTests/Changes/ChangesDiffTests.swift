import Foundation
import StellwerkCore
import Testing

@Suite struct ChangesDiffTests {
    private func sorted(_ totals: DiffTotals) -> [FileChange] {
        totals.files.sorted { $0.path < $1.path }
    }

    /// A committed repo with a gitlink `sub` (a nested repo) and an ignore rule.
    private func makeProject(_ fixture: GitFixture) throws -> String {
        try fixture.initRepo("app")
        try fixture.write("app/m.txt", "a\nb\nc\n")
        try fixture.write("app/d.txt", "gone\n")
        try fixture.write("app/ren.txt", "one\ntwo\nthree\nfour\n")
        try fixture.write("app/mv.txt", "alpha\nbeta\ngamma\ndelta\nepsilon\n")
        try fixture.write("app/bin.dat", Data([0, 1, 2, 0]))
        try fixture.write("app/.gitignore", "ignored.log\n")
        try fixture.commitAll("app")
        try fixture.initRepo("app/sub")
        try fixture.write("app/sub/s.txt", "s\n")
        try fixture.commitAll("app/sub")
        let subCommit = try fixture.git(["rev-parse", "HEAD"], in: "app/sub")
        try fixture.git(["update-index", "--add", "--cacheinfo", "160000,\(subCommit),sub"], in: "app")
        try fixture.git(["commit", "-q", "-m", "gitlink"], in: "app")
        return subCommit
    }

    @Test func sinceStartAndSinceLastCommitShowEveryKindOfChange() throws {
        let fixture = try GitFixture()
        _ = try makeProject(fixture)
        try fixture.write("app/pre.txt", "untracked at start\n")
        let location = try fixture.locate("app")
        let snapshotter = ChangesSnapshotter(git: fixture.tool)
        let diff = ChangesDiff(git: fixture.tool)

        let baseline = try #require(try fixture.expectUnchanged {
            snapshotter.snapshot(location: location, snapshotsRoot: fixture.snapshots, id: "base", objectsID: "base")
        })
        #expect(baseline.snapshotID == "base")
        #expect(baseline.workingRoot == fixture.path("app"))
        #expect(baseline.tree.count == 40)

        try fixture.write("app/m.txt", "a\nB\nc\nd\n")
        try fixture.write("app/new.txt", "1\n2\n3\n")
        try fixture.remove("app/d.txt")
        try fixture.git(["mv", "ren.txt", "renamed.txt"], in: "app")
        try fixture.move("app/mv.txt", "app/moved.txt")
        try fixture.write("app/bin.dat", Data([0, 9, 9, 9, 0]))
        try fixture.write("app/ignored.log", "never\n")
        try fixture.write("app/sub/s.txt", "s2\n")
        try fixture.commitAll("app/sub")

        let common = [
            FileChange(path: "bin.dat", change: .modified, isBinary: true, added: 0, deleted: 0),
            FileChange(path: "d.txt", change: .deleted, added: 0, deleted: 1),
            FileChange(path: "m.txt", change: .modified, added: 2, deleted: 1),
            FileChange(path: "moved.txt", oldPath: "mv.txt", change: .renamed, added: 0, deleted: 0),
            FileChange(path: "new.txt", change: .added, added: 3, deleted: 0),
            FileChange(path: "renamed.txt", oldPath: "ren.txt", change: .renamed, added: 0, deleted: 0),
            FileChange(path: "sub", change: .modified, added: 1, deleted: 1),
        ]
        let sinceStart = try fixture.expectUnchanged {
            try diff.totals(from: .baseline(baseline), location: location, snapshotsRoot: fixture.snapshots)
        }
        let sinceCommit = try fixture.expectUnchanged {
            try diff.totals(from: .lastCommit, location: location, snapshotsRoot: fixture.snapshots)
        }

        #expect(sorted(sinceStart) == common)
        #expect((sinceStart.added, sinceStart.deleted) == (6, 3))
        #expect(sorted(sinceCommit) == (common + [FileChange(path: "pre.txt", change: .added, added: 1, deleted: 0)])
            .sorted { $0.path < $1.path })
        #expect(try fixture.snapshotFolders() == ["base"])
        #expect(!fixture.exists((fixture.snapshots as NSString).appendingPathComponent("base/index")))

        try fixture.git(["add", "new.txt"], in: "app")
        try fixture.git(["commit", "-q", "-m", "during the session", "--", "new.txt"], in: "app")
        let afterCommitStart = try diff.totals(from: .baseline(baseline), location: location, snapshotsRoot: fixture.snapshots)
        let afterCommitLast = try diff.totals(from: .lastCommit, location: location, snapshotsRoot: fixture.snapshots)
        #expect(afterCommitStart.files.map(\.path).contains("new.txt"))
        #expect(afterCommitLast.files.map(\.path).sorted()
            == ["bin.dat", "d.txt", "m.txt", "moved.txt", "pre.txt", "renamed.txt", "sub"])
    }

    @Test func fileDiffOfAModifiedRenamedAndGitlinkPath() throws {
        let fixture = try GitFixture()
        let oldSub = try makeProject(fixture)
        let location = try fixture.locate("app")
        let diff = ChangesDiff(git: fixture.tool)
        try fixture.write("app/m.txt", "a\nB\nc\nd\n")
        try fixture.move("app/ren.txt", "app/renamed.txt")
        try fixture.write("app/sub/s.txt", "s2\n")
        try fixture.commitAll("app/sub")
        let newSub = try fixture.git(["rev-parse", "HEAD"], in: "app/sub")

        let modified = try fixture.expectUnchanged {
            try diff.file(FileChange(path: "m.txt", change: .modified, added: 2, deleted: 1), from: .lastCommit,
                          location: location, snapshotsRoot: fixture.snapshots)
        }
        let renamed = try diff.file(
            FileChange(path: "renamed.txt", oldPath: "ren.txt", change: .renamed, added: 0, deleted: 0),
            from: .lastCommit, location: location, snapshotsRoot: fixture.snapshots
        )
        let gitlink = try diff.file(FileChange(path: "sub", change: .modified, added: 1, deleted: 1), from: .lastCommit,
                                    location: location, snapshotsRoot: fixture.snapshots)

        #expect(modified.change == FileChange(path: "m.txt", change: .modified, added: 2, deleted: 1))
        #expect(modified.hunks.map(\.header) == ["@@ -1,3 +1,4 @@"])
        #expect(modified.hunks.first?.lines == [
            DiffLine(kind: .context, text: "a", oldLine: 1, newLine: 1),
            DiffLine(kind: .deleted, text: "b", oldLine: 2, newLine: nil),
            DiffLine(kind: .added, text: "B", oldLine: nil, newLine: 2),
            DiffLine(kind: .context, text: "c", oldLine: 3, newLine: 3),
            DiffLine(kind: .added, text: "d", oldLine: nil, newLine: 4),
        ])
        #expect(renamed == FileDiff(
            change: FileChange(path: "renamed.txt", oldPath: "ren.txt", change: .renamed, added: 0, deleted: 0),
            hunks: [], truncated: false
        ))
        #expect(gitlink.hunks.first?.lines.map(\.text) == ["Subproject commit \(oldSub)", "Subproject commit \(newSub)"])
        #expect(try fixture.snapshotFolders() == [])
    }

    @Test func fileDiffOutputIsCappedAtTwoMegabytes() throws {
        let fixture = try GitFixture()
        try fixture.initRepo("app")
        try fixture.write("app/keep.txt", "k\n")
        try fixture.commitAll("app")
        let line = String(repeating: "x", count: 30_000) + "\n"
        try fixture.write("app/big.txt", String(repeating: line, count: 100))
        let location = try fixture.locate("app")

        let result = try ChangesDiff(git: fixture.tool).file(
            FileChange(path: "big.txt", change: .added, added: 100, deleted: 0), from: .lastCommit,
            location: location, snapshotsRoot: fixture.snapshots
        )

        let kept = result.hunks.flatMap(\.lines)
        #expect(result.truncated)
        #expect(result.change.change == .added)
        #expect(kept.count < 100)
        #expect(kept.count >= 60)
        #expect(kept.allSatisfy { $0.kind == .added })
    }

    @Test func ignoredFilesNeverAppear() throws {
        let fixture = try GitFixture()
        try fixture.initRepo("app")
        try fixture.write("app/.gitignore", "*.log\nbuild/\n")
        try fixture.commitAll("app")
        let location = try fixture.locate("app")
        let baseline = try #require(ChangesSnapshotter(git: fixture.tool).snapshot(
            location: location, snapshotsRoot: fixture.snapshots, id: "b", objectsID: "b"
        ))
        try fixture.write("app/x.log", "x\n")
        try fixture.write("app/build/out.o", "o\n")

        let diff = ChangesDiff(git: fixture.tool)
        #expect(try diff.totals(from: .baseline(baseline), location: location, snapshotsRoot: fixture.snapshots).files == [])
        #expect(try diff.totals(from: .lastCommit, location: location, snapshotsRoot: fixture.snapshots).files == [])
    }

    @Test func repoWithoutCommitsComparesWithTheEmptyTree() throws {
        let fixture = try GitFixture()
        try fixture.initRepo("fresh")
        try fixture.write("fresh/a.txt", "1\n2\n")
        let location = try fixture.locate("fresh")
        let baseline = try #require(try fixture.expectUnchanged {
            ChangesSnapshotter(git: fixture.tool).snapshot(location: location, snapshotsRoot: fixture.snapshots,
                                                           id: "b", objectsID: "b")
        })
        try fixture.write("fresh/b.txt", "3\n")
        let diff = ChangesDiff(git: fixture.tool)

        let sinceStart = try diff.totals(from: .baseline(baseline), location: location, snapshotsRoot: fixture.snapshots)
        let sinceCommit = try fixture.expectUnchanged {
            try diff.totals(from: .lastCommit, location: location, snapshotsRoot: fixture.snapshots)
        }

        #expect(sinceStart.files == [FileChange(path: "b.txt", change: .added, added: 1, deleted: 0)])
        #expect(sorted(sinceCommit) == [
            FileChange(path: "a.txt", change: .added, added: 2, deleted: 0),
            FileChange(path: "b.txt", change: .added, added: 1, deleted: 0),
        ])
    }

    @Test func cleanFilterInGitattributesNeverRuns() throws {
        let fixture = try GitFixture()
        try fixture.initRepo("app")
        try fixture.write("app/.gitattributes", "*.txt filter=probe\n")
        try fixture.write("app/a.txt", "a\n")
        try fixture.commitAll("app")
        let marker = (fixture.root as NSString).appendingPathComponent("filter-ran")
        try fixture.git(["config", "filter.probe.clean", "touch '\(marker)'; cat"], in: "app")
        try fixture.git(["config", "filter.probe.required", "true"], in: "app")
        try fixture.write("app/a.txt", "a\nb\n")
        try fixture.write("app/c.txt", "c\n")
        let location = try fixture.locate("app")

        let totals = try fixture.expectUnchanged {
            let baseline = try #require(ChangesSnapshotter(git: fixture.tool).snapshot(
                location: location, snapshotsRoot: fixture.snapshots, id: "b", objectsID: "b"
            ))
            #expect(try ChangesDiff(git: fixture.tool)
                .totals(from: .baseline(baseline), location: location, snapshotsRoot: fixture.snapshots).files == [])
            return try ChangesDiff(git: fixture.tool).totals(from: .lastCommit, location: location,
                                                             snapshotsRoot: fixture.snapshots)
        }

        #expect(!fixture.exists(marker))
        #expect(sorted(totals) == [
            FileChange(path: "a.txt", change: .modified, added: 1, deleted: 0),
            FileChange(path: "c.txt", change: .added, added: 1, deleted: 0),
        ])
    }

    @Test func filterInInfoAttributesIsRefusedWithoutRunning() throws {
        let fixture = try GitFixture()
        try fixture.initRepo("app")
        try fixture.write("app/a.txt", "a\n")
        try fixture.commitAll("app")
        let marker = (fixture.root as NSString).appendingPathComponent("filter-ran")
        try fixture.git(["config", "filter.probe.clean", "touch '\(marker)'; cat"], in: "app")
        let location = try fixture.locate("app")
        try fixture.write("app/.git/info/attributes", "*.txt filter=probe\n")
        try fixture.write("app/a.txt", "a\nb\n")

        let baseline = try fixture.expectUnchanged {
            ChangesSnapshotter(git: fixture.tool).snapshot(location: location, snapshotsRoot: fixture.snapshots,
                                                           id: "b", objectsID: "b")
        }
        #expect(baseline == nil)
        #expect(throws: ChangesError.filtersInInfoAttributes) {
            try ChangesDiff(git: fixture.tool).totals(from: .lastCommit, location: location, snapshotsRoot: fixture.snapshots)
        }
        #expect(!fixture.exists(marker))
        #expect(try fixture.snapshotFolders() == [])
    }

    @Test func linkedWorktreeLeavesTheRepoUnchanged() throws {
        let fixture = try GitFixture()
        try fixture.initRepo("app")
        try fixture.write("app/a.txt", "a\n")
        try fixture.commitAll("app")
        try fixture.git(["worktree", "add", "-q", "-b", "feature", fixture.path("app.worktrees/feature"), "HEAD"], in: "app")
        try fixture.write("app/a.txt", "main checkout edit\n")
        let location = try fixture.locate("app.worktrees/feature")

        let totals = try fixture.expectUnchanged {
            let baseline = try #require(ChangesSnapshotter(git: fixture.tool).snapshot(
                location: location, snapshotsRoot: fixture.snapshots, id: "b", objectsID: "b"
            ))
            try fixture.write("app.worktrees/feature/a.txt", "a\nworktree edit\n")
            defer { try? fixture.write("app.worktrees/feature/a.txt", "a\n") }
            return try ChangesDiff(git: fixture.tool).totals(from: .baseline(baseline), location: location,
                                                             snapshotsRoot: fixture.snapshots)
        }

        #expect(totals.files == [FileChange(path: "a.txt", change: .modified, added: 1, deleted: 0)])
    }

    @Test func sha256Repo() throws {
        let fixture = try GitFixture()
        try fixture.initRepo("modern", objectFormat: "sha256")
        try fixture.write("modern/a.txt", "a\n")
        try fixture.commitAll("modern")
        try fixture.write("modern/a.txt", "a\nb\n")
        let location = try fixture.locate("modern")

        let baseline = try #require(try fixture.expectUnchanged {
            ChangesSnapshotter(git: fixture.tool).snapshot(location: location, snapshotsRoot: fixture.snapshots,
                                                           id: "b", objectsID: "b")
        })
        let totals = try fixture.expectUnchanged {
            try ChangesDiff(git: fixture.tool).totals(from: .lastCommit, location: location, snapshotsRoot: fixture.snapshots)
        }

        #expect(baseline.tree.count == 64)
        #expect(totals.files == [FileChange(path: "a.txt", change: .modified, added: 1, deleted: 0)])
    }

    @Test func pathsWithSpaceTabAndNonASCII() throws {
        let fixture = try GitFixture()
        try fixture.initRepo("app")
        try fixture.write("app/keep.txt", "k\n")
        try fixture.commitAll("app")
        let names = ["with space.txt", "tab\there.txt", "Übersicht é.txt", "glob*[1].txt"]
        for (index, name) in names.enumerated() {
            try fixture.write("app/" + name, String(repeating: "line\n", count: index + 1))
        }
        let location = try fixture.locate("app")
        let diff = ChangesDiff(git: fixture.tool)

        let totals = try diff.totals(from: .lastCommit, location: location, snapshotsRoot: fixture.snapshots)
        let tabbed = try diff.file(FileChange(path: "tab\there.txt", change: .added, added: 2, deleted: 0),
                                   from: .lastCommit, location: location, snapshotsRoot: fixture.snapshots)
        let spaced = try diff.file(FileChange(path: "with space.txt", change: .added, added: 1, deleted: 0),
                                   from: .lastCommit, location: location, snapshotsRoot: fixture.snapshots)

        #expect(Set(totals.files) == [
            FileChange(path: "with space.txt", change: .added, added: 1, deleted: 0),
            FileChange(path: "tab\there.txt", change: .added, added: 2, deleted: 0),
            FileChange(path: "Übersicht é.txt", change: .added, added: 3, deleted: 0),
            FileChange(path: "glob*[1].txt", change: .added, added: 4, deleted: 0),
        ])
        #expect(try diff.file(FileChange(path: "glob*[1].txt", change: .added, added: 4, deleted: 0), from: .lastCommit,
                              location: location, snapshotsRoot: fixture.snapshots).change.added == 4)
        #expect(tabbed.change == FileChange(path: "tab\there.txt", change: .added, added: 2, deleted: 0))
        #expect(spaced.change == FileChange(path: "with space.txt", change: .added, added: 1, deleted: 0))
    }

    @Test func missingBaselineFolderIsReported() throws {
        let fixture = try GitFixture()
        try fixture.initRepo("app")
        let location = try fixture.locate("app")
        let gone = ChangesBaseline(snapshotID: "gone", tree: GitLocatorTests.sha1EmptyTree, workingRoot: location.toplevel)

        #expect(throws: ChangesError.baselineMissing) {
            try ChangesDiff(git: fixture.tool).totals(from: .baseline(gone), location: location,
                                                      snapshotsRoot: fixture.snapshots)
        }
    }

    @Test func gitFailureCarriesItsMessage() throws {
        let fixture = try GitFixture()
        try fixture.initRepo("app")
        let location = try fixture.locate("app")
        try fixture.remove("app/.git")

        do {
            _ = try ChangesDiff(git: fixture.tool).totals(from: .lastCommit, location: location,
                                                          snapshotsRoot: fixture.snapshots)
            Issue.record("expected a failure")
        } catch {
            guard case .gitFailed(let message) = error else {
                Issue.record("expected gitFailed, got \(error)")
                return
            }
            #expect(!message.isEmpty)
        }
        #expect(try fixture.snapshotFolders() == [])
    }
}
