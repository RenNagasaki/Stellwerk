import Foundation

/// Lists the subfolders of one folder for the folder browser. Read only.
public struct FolderLister: Sendable {
    public init() {}

    /// Direct subfolders (hidden folders and packages left out) sorted like the Finder.
    /// Throws when `folder` cannot be read.
    public func list(_ folder: URL, home: URL) throws -> [FolderEntry] {
        let path = ProjectPath.standardize(folder.path)
        let base = URL(fileURLWithPath: path, isDirectory: true)
        let inHome = path == ProjectPath.standardize(home.path)
        return try FolderInspection.visibleSubfolders(of: base, followLinks: true)
            .map { url in
                // Looking inside Desktop, Documents or Downloads asks the user for access (macOS privacy).
                if inHome && FolderScanner.protectedFolderNames.contains(url.lastPathComponent) {
                    return FolderEntry(
                        name: url.lastPathComponent, path: ProjectPath.standardize(url.path), kind: .folder(repoCount: nil)
                    )
                }
                return entry(for: url, countsRepos: !inHome)
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Nil at the file system root.
    public func parent(of folder: URL) -> URL? {
        let path = ProjectPath.standardize(folder.path)
        guard path != "/" else { return nil }
        return URL(fileURLWithPath: ProjectPath.standardize((path as NSString).deletingLastPathComponent), isDirectory: true)
    }

    public func exists(_ folder: URL) -> Bool {
        FolderInspection.isDirectory(folder)
    }

    private func entry(for url: URL, countsRepos: Bool) -> FolderEntry {
        let name = url.lastPathComponent
        let path = ProjectPath.standardize(url.path)
        if FolderInspection.isRepo(url) {
            let head = GitHead.read(repo: url)
            return FolderEntry(name: name, path: path, kind: .repo(branch: head.branch, detachedCommit: head.detachedCommit))
        }
        guard countsRepos else { return FolderEntry(name: name, path: path, kind: .folder(repoCount: nil)) }
        let repoCount = (try? FolderInspection.visibleSubfolders(of: url, followLinks: true))?
            .filter(FolderInspection.isRepo).count ?? 0
        return FolderEntry(name: name, path: path, kind: .folder(repoCount: repoCount))
    }
}

/// Branch or detached commit of a repo, read from `.git/HEAD` without running git.
enum GitHead {
    static func read(repo: URL) -> (branch: String?, detachedCommit: String?) {
        guard let gitDir = gitDirectory(of: repo),
              let content = try? String(contentsOf: gitDir.appendingPathComponent("HEAD"), encoding: .utf8)
        else { return (nil, nil) }
        return parse(content)
    }

    static func parse(_ content: String) -> (branch: String?, detachedCommit: String?) {
        let head = content.trimmingCharacters(in: .whitespacesAndNewlines)
        let branchPrefix = "ref: refs/heads/"
        if head.hasPrefix(branchPrefix) {
            let branch = String(head.dropFirst(branchPrefix.count))
            return (branch.isEmpty ? nil : branch, nil)
        }
        if [40, 64].contains(head.count), head.allSatisfy(\.isHexDigit) {
            return (nil, String(head.prefix(7)).lowercased())
        }
        return (nil, nil)
    }

    /// `.git` is the git directory itself or, in worktrees and submodules, a file `gitdir: <path>`.
    private static func gitDirectory(of repo: URL) -> URL? {
        let dotGit = repo.appendingPathComponent(".git")
        if FolderInspection.isDirectory(dotGit) { return dotGit }
        guard let content = try? String(contentsOf: dotGit, encoding: .utf8) else { return nil }
        let prefix = "gitdir:"
        guard let line = content.split(whereSeparator: \.isNewline).first(where: { $0.hasPrefix(prefix) }) else {
            return nil
        }
        let target = line.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
        guard !target.isEmpty else { return nil }
        if target.hasPrefix("/") { return URL(fileURLWithPath: target, isDirectory: true) }
        return repo.appendingPathComponent(target, isDirectory: true).standardizedFileURL
    }
}
