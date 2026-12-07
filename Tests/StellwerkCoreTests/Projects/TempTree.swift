import Foundation
import StellwerkCore

/// A temp folder per test; `remove()` restores permissions it changed and deletes the tree.
final class TempTree {
    let root: URL
    private var lockedFolders: [URL] = []

    init() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("stellwerk-tests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        root = URL(fileURLWithPath: ProjectPath.standardize(base.path), isDirectory: true)
    }

    func url(_ relative: String) -> URL {
        root.appendingPathComponent(relative, isDirectory: true)
    }

    func path(_ relative: String) -> String {
        ProjectPath.standardize(url(relative).path)
    }

    @discardableResult
    func folder(_ relative: String) throws -> URL {
        let folder = url(relative)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    func repo(_ relative: String, head: String = "ref: refs/heads/main\n") throws {
        let gitDir = try folder(relative + "/.git")
        try file(gitDir.appendingPathComponent("HEAD"), head)
    }

    func file(_ relative: String, _ content: String) throws {
        try file(url(relative), content)
    }

    func link(_ relative: String, to target: String) throws {
        try FileManager.default.createSymbolicLink(at: url(relative), withDestinationURL: url(target))
    }

    func lock(_ relative: String) throws {
        let folder = url(relative)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: folder.path)
        lockedFolders.append(folder)
    }

    func remove() {
        for folder in lockedFolders {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        }
        try? FileManager.default.removeItem(at: root)
    }

    private func file(_ url: URL, _ content: String) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(content.utf8).write(to: url)
    }
}
