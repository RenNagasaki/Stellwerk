import Foundation
import StellwerkCore
import Testing

struct FolderListerTests {
    private let lister = FolderLister()

    @Test func listsVisibleSubfoldersInFinderOrder() throws {
        let tree = try TempTree()
        defer { tree.remove() }
        for name in ["b", "a10", "a2", "Z", ".secret", "Tool.app"] { try tree.folder("base/" + name) }
        try tree.file("base/readme.txt", "x")

        let entries = try lister.list(tree.url("base"), home: tree.url("home"))

        #expect(entries.map(\.name) == ["a2", "a10", "b", "Z"])
        #expect(entries.map(\.path) == ["a2", "a10", "b", "Z"].map { tree.path("base/" + $0) })
    }

    @Test func repoBranchAndDetachedCommitComeFromHead() throws {
        let tree = try TempTree()
        defer { tree.remove() }
        try tree.repo("base/branch", head: "ref: refs/heads/feature/payment-v2\n")
        try tree.repo("base/sha1", head: "0123456789abcdef0123456789abcdef01234567\n")
        try tree.repo("base/sha256", head: String(repeating: "fedcba98", count: 8) + "\n")
        try tree.repo("base/short-hex", head: "abc1234\n")
        try tree.folder("base/no-head/.git")

        let kinds = Dictionary(uniqueKeysWithValues: try lister.list(tree.url("base"), home: tree.url("home")).map { ($0.name, $0.kind) })

        #expect(kinds["branch"] == .repo(branch: "feature/payment-v2", detachedCommit: nil))
        #expect(kinds["sha1"] == .repo(branch: nil, detachedCommit: "0123456"))
        #expect(kinds["sha256"] == .repo(branch: nil, detachedCommit: "fedcba9"))
        #expect(kinds["short-hex"] == .repo(branch: nil, detachedCommit: nil))
        #expect(kinds["no-head"] == .repo(branch: nil, detachedCommit: nil))
    }

    @Test func worktreeGitFileIsFollowed() throws {
        let tree = try TempTree()
        defer { tree.remove() }
        try tree.file("store/worktrees/rel/HEAD", "ref: refs/heads/feature/relative\n")
        try tree.file("store/worktrees/abs/HEAD", "ref: refs/heads/absolute\n")
        try tree.file("base/rel/.git", "gitdir: ../../store/worktrees/rel\n")
        try tree.file("base/abs/.git", "gitdir: \(tree.path("store/worktrees/abs"))\n")
        try tree.file("base/broken/.git", "gitdir: ../../store/worktrees/missing\n")

        let kinds = Dictionary(uniqueKeysWithValues: try lister.list(tree.url("base"), home: tree.url("home")).map { ($0.name, $0.kind) })

        #expect(kinds["rel"] == .repo(branch: "feature/relative", detachedCommit: nil))
        #expect(kinds["abs"] == .repo(branch: "absolute", detachedCommit: nil))
        #expect(kinds["broken"] == .repo(branch: nil, detachedCommit: nil))
    }

    @Test func plainFolderCountsDirectRepos() throws {
        let tree = try TempTree()
        defer { tree.remove() }
        try tree.repo("base/group/one")
        try tree.repo("base/group/two")
        try tree.repo("base/group/.hidden-repo")
        try tree.repo("base/group/plain/nested")
        try tree.folder("base/empty")

        let kinds = Dictionary(uniqueKeysWithValues: try lister.list(tree.url("base"), home: tree.url("home")).map { ($0.name, $0.kind) })

        #expect(kinds["group"] == .folder(repoCount: 2))
        #expect(kinds["empty"] == .folder(repoCount: 0))
    }

    @Test func entriesInTheHomeFolderHaveNoRepoCount() throws {
        let tree = try TempTree()
        defer { tree.remove() }
        try tree.repo("home/Documents/r")
        try tree.repo("home/project", head: "ref: refs/heads/main\n")

        let entries = try lister.list(tree.url("home/"), home: tree.url("home"))

        #expect(entries == [
            FolderEntry(name: "Documents", path: tree.path("home/Documents"), kind: .folder(repoCount: nil)),
            FolderEntry(name: "project", path: tree.path("home/project"), kind: .repo(branch: "main", detachedCommit: nil)),
        ])
    }

    @Test func protectedHomeFoldersAreNotLookedIntoEvenWhenTheyAreRepos() throws {
        let tree = try TempTree()
        defer { tree.remove() }
        try tree.repo("home/Desktop")
        try tree.repo("home/Downloads")
        try tree.repo("home/Music")

        let entries = try lister.list(tree.url("home"), home: tree.url("home"))

        #expect(entries == [
            FolderEntry(name: "Desktop", path: tree.path("home/Desktop"), kind: .folder(repoCount: nil)),
            FolderEntry(name: "Downloads", path: tree.path("home/Downloads"), kind: .folder(repoCount: nil)),
            FolderEntry(name: "Music", path: tree.path("home/Music"), kind: .repo(branch: "main", detachedCommit: nil)),
        ])
    }

    @Test func unreadableOrMissingFolderThrows() throws {
        let tree = try TempTree()
        defer { tree.remove() }
        try tree.folder("locked/inside")
        try tree.lock("locked")

        #expect(throws: (any Error).self) { try lister.list(tree.url("locked"), home: tree.url("home")) }
        #expect(throws: (any Error).self) { try lister.list(tree.url("absent"), home: tree.url("home")) }
    }

    @Test func parentStopsAtTheRoot() throws {
        let tree = try TempTree()
        defer { tree.remove() }
        try tree.folder("a/b")

        #expect(lister.parent(of: tree.url("a/b/"))?.path == tree.path("a"))
        #expect(lister.parent(of: URL(fileURLWithPath: "/usr"))?.path == "/")
        #expect(lister.parent(of: URL(fileURLWithPath: "/")) == nil)
    }

    @Test func existsOnlyForFolders() throws {
        let tree = try TempTree()
        defer { tree.remove() }
        try tree.folder("dir")
        try tree.file("file", "x")

        #expect(lister.exists(tree.url("dir")))
        #expect(!lister.exists(tree.url("file")))
        #expect(!lister.exists(tree.url("absent")))
    }
}
