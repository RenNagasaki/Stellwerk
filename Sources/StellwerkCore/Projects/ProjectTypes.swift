import Foundation

/// A folder below the main folder that is no git repo and directly contains `repoCount` git repos.
public struct DetectedFolderGroup: Equatable, Sendable {
    public let path: String
    public let repoCount: Int

    public init(path: String, repoCount: Int) {
        self.path = path
        self.repoCount = repoCount
    }
}

public enum FolderScanResult: Equatable, Sendable {
    /// `complete` is false when a cap was hit or a subfolder could not be read; such a result never retires a group.
    case scanned([DetectedFolderGroup], complete: Bool)
    case mainFolderMissing
}

public enum FolderEntryKind: Equatable, Sendable {
    case repo(branch: String?, detachedCommit: String?)
    /// `repoCount` is nil when it was not counted (entries directly in the home folder).
    case folder(repoCount: Int?)
}

/// One subfolder in the new project dialog's folder browser.
public struct FolderEntry: Equatable, Sendable, Identifiable {
    public let name: String
    public let path: String
    public let kind: FolderEntryKind

    public var id: String { path }

    public init(name: String, path: String, kind: FolderEntryKind) {
        self.name = name
        self.path = path
        self.kind = kind
    }
}

/// The one spelling of a folder path that Stellwerk stores and compares.
public enum ProjectPath {
    /// Tilde expanded, symlinks resolved, `.` and `..` removed, no trailing slash.
    public static func standardize(_ path: String) -> String {
        let expanded = (path as NSString).expandingTildeInPath
        let resolved = URL(fileURLWithPath: expanded).resolvingSymlinksInPath().standardizedFileURL.path
        guard resolved.count > 1, resolved.hasSuffix("/") else { return resolved }
        return String(resolved.dropLast())
    }

    /// True when `path` is `folder` or lies below it, compared by whole components.
    public static func isInside(_ path: String, folder: String) -> Bool {
        let inner = components(standardize(path))
        let outer = components(standardize(folder))
        return inner.count >= outer.count && Array(inner.prefix(outer.count)) == outer
    }

    private static func components(_ path: String) -> [Substring] {
        path.split(separator: "/")
    }
}
