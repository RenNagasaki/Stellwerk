import Foundation

/// Where a folder lives in git. Every path is standardized.
public struct GitLocation: Equatable, Sendable {
    public let toplevel: String
    public let gitDir: String
    public let commonDir: String
    /// Path of the folder relative to `toplevel`, with a trailing slash; empty at the toplevel.
    public let prefix: String
    /// Nil on a detached HEAD.
    public let branch: String?
    public let hasCommit: Bool
    /// The main worktree: parent of `commonDir` when that ends in `.git`, else `toplevel`.
    public let repoRoot: String
    /// The empty tree id of the repo's object format.
    public let emptyTree: String

    public init(
        toplevel: String,
        gitDir: String,
        commonDir: String,
        prefix: String,
        branch: String?,
        hasCommit: Bool,
        repoRoot: String,
        emptyTree: String
    ) {
        self.toplevel = toplevel
        self.gitDir = gitDir
        self.commonDir = commonDir
        self.prefix = prefix
        self.branch = branch
        self.hasCommit = hasCommit
        self.repoRoot = repoRoot
        self.emptyTree = emptyTree
    }
}

public enum GitLocateResult: Equatable, Sendable {
    case repo(GitLocation)
    case notRepository
    /// git found a repo but refused it (for example `safe.directory`); git's message, localized by git.
    case refused(String)
    case gitUnavailable
    case gitTooOld(version: String)
    /// A filter in `<commonDir>/info/attributes` would run on a snapshot, so no snapshot or diff is taken.
    case filtersInInfoAttributes(GitLocation)
}

public enum GitLocator {
    static let timeout: Duration = .seconds(10)

    /// `entryExists` answers whether a file or folder exists at a path; it tells a refused repo from no repo.
    public static func locate(
        folder: String,
        git resolution: GitToolResolution,
        entryExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> GitLocateResult {
        let git: GitTool
        switch resolution {
        case .ready(let tool): git = tool
        case .unavailable: return .gitUnavailable
        case .tooOld(let version): return .gitTooOld(version: version)
        }
        let folder = ProjectPath.standardize(folder)
        let environment = ReadOnlyGit.environment(emptyTree: nil)
        func run(_ arguments: [String]) -> CapturedResult? {
            git.run(["-C", folder] + ReadOnlyGit.config + arguments, environment: environment, timeout: timeout)
        }

        guard let parsed = run(["rev-parse", "--path-format=absolute", "--show-toplevel", "--git-dir", "--git-common-dir",
                                "--show-prefix"])
        else { return .refused("") }
        guard parsed.result.exitStatus == 0 else {
            guard hasGitEntry(above: folder, entryExists: entryExists) else { return .notRepository }
            return .refused(text(parsed.stderr))
        }
        let lines = String(decoding: parsed.result.stdout, as: UTF8.self)
            .split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard lines.count >= 4, !lines[0].isEmpty, !lines[1].isEmpty, !lines[2].isEmpty else {
            return .refused(text(parsed.stderr))
        }
        let toplevel = ProjectPath.standardize(lines[0])
        let gitDir = ProjectPath.standardize(lines[1])
        let commonDir = ProjectPath.standardize(lines[2])

        guard let hashed = run(["hash-object", "-t", "tree", "/dev/null"]) else { return .refused("") }
        guard hashed.result.exitStatus == 0, let emptyTree = objectID(hashed.result.stdout) else {
            return .refused(text(hashed.stderr))
        }

        var branch: String?
        if let symbolic = run(["symbolic-ref", "--short", "-q", "HEAD"]), symbolic.result.exitStatus == 0 {
            let name = text(symbolic.result.stdout)
            branch = name.isEmpty ? nil : name
        }
        let hasCommit = run(["rev-parse", "-q", "--verify", "HEAD"])?.result.exitStatus == 0

        let repoRoot = (commonDir as NSString).lastPathComponent == ".git"
            ? (commonDir as NSString).deletingLastPathComponent
            : toplevel
        let location = GitLocation(
            toplevel: toplevel, gitDir: gitDir, commonDir: commonDir, prefix: lines[3], branch: branch,
            hasCommit: hasCommit, repoRoot: ProjectPath.standardize(repoRoot), emptyTree: emptyTree
        )
        if infoAttributesConfigureFilters(commonDir: commonDir) { return .filtersInInfoAttributes(location) }
        return .repo(location)
    }

    /// True when `<commonDir>/info/attributes` sets a `filter=` attribute on any pattern or macro.
    static func infoAttributesConfigureFilters(commonDir: String) -> Bool {
        let path = (commonDir as NSString).appendingPathComponent("info/attributes")
        guard let data = FileManager.default.contents(atPath: path) else { return false }
        for line in String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline) {
            let fields = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard let first = fields.first, !first.hasPrefix("#") else { continue }
            if fields.dropFirst().contains(where: { $0.hasPrefix("filter=") }) { return true }
        }
        return false
    }

    /// A hex object id (sha1 or sha256) from the first line of `data`.
    static func objectID(_ data: Data) -> String? {
        let id = text(data)
        guard id.count == 40 || id.count == 64, id.allSatisfy(\.isHexDigit) else { return nil }
        return id
    }

    static func text(_ data: Data) -> String {
        String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func hasGitEntry(above folder: String, entryExists: (String) -> Bool) -> Bool {
        var current = folder
        while true {
            if entryExists((current as NSString).appendingPathComponent(".git")) { return true }
            let parent = (current as NSString).deletingLastPathComponent
            if parent == current || parent.isEmpty { return false }
            current = parent
        }
    }
}
