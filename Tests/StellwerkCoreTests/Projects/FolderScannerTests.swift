import Foundation
import StellwerkCore
import Testing

struct FolderScannerTests {
    private let scanner = FolderScanner()

    private func groups(_ tree: TempTree, _ list: [(String, Int)]) -> [DetectedFolderGroup] {
        list.map { DetectedFolderGroup(path: tree.path($0.0), repoCount: $0.1) }
    }

    @Test func treeYieldsExactlyTheFolderGroups() throws {
        let tree = try TempTree()
        defer { tree.remove() }
        try tree.repo("main/direct-repo")
        try tree.repo("main/work/alpha")
        try tree.repo("main/work/beta")
        try tree.repo("main/work/beta/vendor/inner")
        try tree.folder("main/work/notes")
        try tree.repo("main/deep/a/b/c")
        try tree.repo("main/.hidden/r")
        try tree.repo("main/Tool.app/r")
        try tree.link("main/linked", to: "main/work")
        try tree.folder("main/plain/x/y")
        try tree.repo("main/mixed/m1")
        try tree.repo("main/mixed/sub/r")
        try tree.file("main/loose.txt", "x")

        let result = scanner.scan(mainFolder: tree.url("main"), home: tree.url("home"))

        #expect(result == .scanned(groups(tree, [("main/deep/a/b", 1), ("main/mixed", 1), ("main/mixed/sub", 1), ("main/work", 2)]), complete: true))
    }

    @Test func depthCapMarksIncompleteAndKeepsGroupsFound() throws {
        let tree = try TempTree()
        defer { tree.remove() }
        try tree.repo("main/g/r1")
        try tree.repo("main/l1/l2/r")

        let capped = scanner.scan(mainFolder: tree.url("main"), home: tree.url("home"), maxDepth: 2)
        let deeper = scanner.scan(mainFolder: tree.url("main"), home: tree.url("home"), maxDepth: 3)

        #expect(capped == .scanned(groups(tree, [("main/g", 1)]), complete: false))
        #expect(deeper == .scanned(groups(tree, [("main/g", 1), ("main/l1/l2", 1)]), complete: true))
    }

    @Test func folderCapMarksIncompleteAndKeepsGroupsFound() throws {
        let tree = try TempTree()
        defer { tree.remove() }
        try tree.repo("main/a/r1")
        try tree.repo("main/b/r2")
        try tree.repo("main/c/r3")

        let capped = scanner.scan(mainFolder: tree.url("main"), home: tree.url("home"), maxFolders: 5)
        let exact = scanner.scan(mainFolder: tree.url("main"), home: tree.url("home"), maxFolders: 6)

        #expect(capped == .scanned(groups(tree, [("main/a", 1), ("main/b", 1)]), complete: false))
        #expect(exact == .scanned(groups(tree, [("main/a", 1), ("main/b", 1), ("main/c", 1)]), complete: true))
    }

    @Test func missingFileOrUnreadableMainFolderIsMissing() throws {
        let tree = try TempTree()
        defer { tree.remove() }
        try tree.file("file", "x")
        try tree.repo("locked/g/r")
        try tree.lock("locked")

        #expect(scanner.scan(mainFolder: tree.url("absent"), home: tree.url("home")) == .mainFolderMissing)
        #expect(scanner.scan(mainFolder: tree.url("file"), home: tree.url("home")) == .mainFolderMissing)
        #expect(scanner.scan(mainFolder: tree.url("locked"), home: tree.url("home")) == .mainFolderMissing)
    }

    @Test func unreadableSubfolderMarksIncomplete() throws {
        let tree = try TempTree()
        defer { tree.remove() }
        try tree.repo("main/g/r")
        try tree.repo("main/locked/h/r")
        try tree.lock("main/locked")

        let result = scanner.scan(mainFolder: tree.url("main"), home: tree.url("home"))

        #expect(result == .scanned(groups(tree, [("main/g", 1)]), complete: false))
    }

    @Test func protectedHomeFoldersAreSkippedUnlessTheMainFolderIsThere() throws {
        let tree = try TempTree()
        defer { tree.remove() }
        try tree.repo("home/code/r")
        try tree.repo("home/Documents/proj/r")
        try tree.repo("home/Desktop/d/r")
        try tree.repo("home/Downloads/x/r")

        let fromHome = scanner.scan(mainFolder: tree.url("home"), home: tree.url("home"))
        let fromDocuments = scanner.scan(mainFolder: tree.url("home/Documents"), home: tree.url("home"))
        let fromAbove = scanner.scan(mainFolder: tree.root, home: tree.url("home"))

        #expect(fromHome == .scanned(groups(tree, [("home/code", 1)]), complete: true))
        #expect(fromDocuments == .scanned(groups(tree, [("home/Documents/proj", 1)]), complete: true))
        #expect(fromAbove == .scanned(groups(tree, [("home/code", 1)]), complete: true))
    }

    @Test func mainFolderThatIsARepoHasNoGroups() throws {
        let tree = try TempTree()
        defer { tree.remove() }
        try tree.repo("main")
        try tree.repo("main/packages/r")

        #expect(scanner.scan(mainFolder: tree.url("main"), home: tree.url("home")) == .scanned([], complete: true))
    }

    @Test func worktreesFoldersAreNeverGroups() throws {
        let tree = try TempTree()
        defer { tree.remove() }
        try tree.repo("main/app")
        try tree.file("main/app.worktrees/fix/.git", "gitdir: ../../app/.git/worktrees/fix\n")
        try tree.file("main/app.worktrees/other/.git", "gitdir: ../../app/.git/worktrees/other\n")
        try tree.repo("main/nested/lib.worktrees/x/r")
        try tree.repo("main/work/alpha")

        let result = scanner.scan(mainFolder: tree.url("main"), home: tree.url("home"))

        #expect(result == .scanned(groups(tree, [("main/work", 1)]), complete: true))
    }

    @Test func symlinkedMainFolderReturnsStandardizedPaths() throws {
        let tree = try TempTree()
        defer { tree.remove() }
        try tree.repo("real/g/r")
        try tree.link("alias", to: "real")

        let result = scanner.scan(mainFolder: tree.url("alias/"), home: tree.url("home"))

        #expect(result == .scanned(groups(tree, [("real/g", 1)]), complete: true))
    }
}
