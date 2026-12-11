import Foundation
import StellwerkCore
import Testing

struct ProjectPathTests {
    @Test func trailingSlashAndDotsAreRemoved() {
        #expect(ProjectPath.standardize("/usr/bin/") == "/usr/bin")
        #expect(ProjectPath.standardize("/usr/./lib/../bin") == "/usr/bin")
        #expect(ProjectPath.standardize("/") == "/")
    }

    @Test func tildeIsExpanded() {
        #expect(ProjectPath.standardize("~/x") == ProjectPath.standardize(NSHomeDirectory() + "/x"))
    }

    @Test func symlinkedFolderAndItsTargetAreOnePath() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let target = base.appendingPathComponent("target")
        let link = base.appendingPathComponent("link")
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)

        #expect(ProjectPath.standardize(link.path) == ProjectPath.standardize(target.path))
        #expect(ProjectPath.standardize(link.path).hasSuffix("/target"))
    }

    @Test func privateVarAndVarSpellingsMatch() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = folder.path
        let other = path.hasPrefix("/private/") ? String(path.dropFirst("/private".count)) : "/private" + path

        #expect(ProjectPath.standardize(path) == ProjectPath.standardize(other))
    }

    @Test func insideComparesWholeComponents() {
        #expect(ProjectPath.isInside("/a/foo/x", folder: "/a/foo"))
        #expect(ProjectPath.isInside("/a/foo", folder: "/a/foo/"))
        #expect(!ProjectPath.isInside("/a/foobar/x", folder: "/a/foo"))
        #expect(!ProjectPath.isInside("/a", folder: "/a/foo"))
    }
}
