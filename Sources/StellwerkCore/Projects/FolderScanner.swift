import Foundation

/// Finds folder groups below a main folder: non-repo folders that directly contain git repos. Read only.
/// Folders named `*.worktrees` hold Stellwerk's own worktrees and are skipped.
public struct FolderScanner: Sendable {
    public static let protectedFolderNames = ["Desktop", "Documents", "Downloads"]
    public static let worktreesSuffix = ".worktrees"

    public init() {}

    /// Breadth first in sorted order; a folder at `maxDepth` that still has subfolders, more than
    /// `maxFolders` examined folders or an unreadable subfolder make the result incomplete.
    public func scan(mainFolder: URL, home: URL, maxDepth: Int = 6, maxFolders: Int = 5000) -> FolderScanResult {
        let root = URL(fileURLWithPath: ProjectPath.standardize(mainFolder.path), isDirectory: true)
        guard FolderInspection.isDirectory(root), (try? FolderInspection.children(of: root)) != nil else {
            return .mainFolderMissing
        }
        if FolderInspection.isRepo(root) { return .scanned([], complete: true) }

        let homePath = ProjectPath.standardize(home.path)
        // macOS asks for privacy consent when these are entered; a main folder there is the opt-in.
        let protected = Set(Self.protectedFolderNames.map { ProjectPath.standardize(homePath + "/" + $0) })

        var groups: [DetectedFolderGroup] = []
        var complete = true
        var examined = 0
        var queue: [(url: URL, depth: Int)] = [(root, 0)]
        var index = 0

        scanning: while index < queue.count {
            let (folder, depth) = queue[index]
            index += 1
            guard let subfolders = try? FolderInspection.visibleSubfolders(of: folder, followLinks: false) else {
                complete = false
                continue
            }
            let candidates = subfolders
                .filter { !protected.contains($0.path) && !$0.lastPathComponent.hasSuffix(Self.worktreesSuffix) }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
            if depth >= maxDepth {
                if !candidates.isEmpty { complete = false }
                continue
            }
            var repoCount = 0
            for child in candidates {
                examined += 1
                if examined > maxFolders {
                    complete = false
                    break scanning
                }
                if FolderInspection.isRepo(child) {
                    repoCount += 1
                } else {
                    queue.append((child, depth + 1))
                }
            }
            if depth > 0, repoCount > 0 {
                groups.append(DetectedFolderGroup(path: ProjectPath.standardize(folder.path), repoCount: repoCount))
            }
        }

        return .scanned(groups.sorted { $0.path < $1.path }, complete: complete)
    }
}
