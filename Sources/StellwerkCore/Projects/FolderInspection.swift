import Foundation

/// File-system checks shared by the scanner and the lister. Read only.
enum FolderInspection {
    static func isHidden(_ url: URL) -> Bool {
        if url.lastPathComponent.hasPrefix(".") { return true }
        return (try? url.resourceValues(forKeys: [.isHiddenKey]))?.isHidden ?? false
    }

    static func isPackage(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isPackageKey]))?.isPackage ?? false
    }

    static func isSymbolicLink(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink ?? false
    }

    /// Follows symlinks, so a link to a folder counts as a directory.
    static func isDirectory(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    /// A git repo contains `.git` as a folder or, for worktrees and submodules, as a file.
    static func isRepo(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.appendingPathComponent(".git").path)
    }

    /// Child URLs built from `url`, so they keep its spelling of the path.
    static func children(of url: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(atPath: url.path)
            .map { url.appendingPathComponent($0) }
    }

    /// Visible, non-package folders; symlinks only when `followLinks` is set.
    static func visibleSubfolders(of url: URL, followLinks: Bool) throws -> [URL] {
        try children(of: url).filter { child in
            (followLinks || !isSymbolicLink(child))
                && isDirectory(child)
                && !isHidden(child)
                && !isPackage(child)
        }
    }
}
