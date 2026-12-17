import Foundation

public struct WorktreePlan: Equatable, Sendable {
    public let name: String
    /// `<parent of the repo root>/<repo>.worktrees/<name>`
    public let path: String
    /// `stellwerk/<name>`
    public let branch: String

    public init(name: String, path: String, branch: String) {
        self.name = name
        self.path = path
        self.branch = branch
    }
}

public enum WorktreePlanError: Error, Equatable, Sendable {
    /// A branch named `stellwerk` makes every `stellwerk/<name>` branch impossible.
    case stellwerkBranchExists
    case repoRootIsHomeOrRoot
    case noCommit
    case noFreeName
}

public enum WorktreePlanner {
    public static let branchPrefix = "stellwerk"
    public static let maxNameLength = 40
    public static let defaultName = "session"
    static let maxSuffix = 999

    /// `requested` (the edited name) wins over `sessionName` when it gives a non-empty slug. `pathExists` and
    /// `branchExists` (a local branch name such as `stellwerk/x`) are the lookups a free name is checked against.
    public static func plan(
        sessionName: String,
        requested: String?,
        location: GitLocation,
        home: String,
        pathExists: (String) -> Bool,
        branchExists: (String) -> Bool
    ) -> Result<WorktreePlan, WorktreePlanError> {
        let repoRoot = ProjectPath.standardize(location.repoRoot)
        guard repoRoot != "/", repoRoot != ProjectPath.standardize(home) else { return .failure(.repoRootIsHomeOrRoot) }
        guard location.hasCommit else { return .failure(.noCommit) }
        guard !branchExists(branchPrefix) else { return .failure(.stellwerkBranchExists) }

        let requestedSlug = requested.map(slug) ?? ""
        let base = requestedSlug.isEmpty ? (slug(sessionName).isEmpty ? defaultName : slug(sessionName)) : requestedSlug
        let container = ((repoRoot as NSString).deletingLastPathComponent as NSString)
            .appendingPathComponent((repoRoot as NSString).lastPathComponent + ".worktrees")

        for number in 1...maxSuffix {
            let suffix = number == 1 ? "" : "-\(number)"
            let name = trimmed(base, toFit: maxNameLength - suffix.count) + suffix
            let path = (container as NSString).appendingPathComponent(name)
            let branch = branchPrefix + "/" + name
            if !pathExists(path) && !branchExists(branch) {
                return .success(WorktreePlan(name: name, path: path, branch: branch))
            }
        }
        return .failure(.noFreeName)
    }

    /// Lowercase ASCII letters, digits and single dashes, at most `maxNameLength` characters; may be empty.
    public static func slug(_ text: String) -> String {
        let folded = text.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil)
            .lowercased()
        var result = ""
        var pendingDash = false
        for scalar in folded.unicodeScalars {
            let isAllowed = (scalar >= "a" && scalar <= "z") || (scalar >= "0" && scalar <= "9")
            if isAllowed {
                if pendingDash && !result.isEmpty { result.append("-") }
                pendingDash = false
                result.unicodeScalars.append(scalar)
            } else {
                pendingDash = true
            }
        }
        return trimmed(result, toFit: maxNameLength)
    }

    private static func trimmed(_ name: String, toFit length: Int) -> String {
        var cut = String(name.prefix(max(0, length)))
        while cut.hasSuffix("-") { cut.removeLast() }
        return cut
    }
}

public struct WorktreeCreateFailure: Error, Equatable, Sendable {
    /// git's stderr as is (localized by git); nil when git did not start or did not finish in time.
    public let message: String?
    /// Left behind by the failed call; Stellwerk never removes them.
    public let branchLeftBehind: String?
    public let folderLeftBehind: String?

    public init(message: String?, branchLeftBehind: String?, folderLeftBehind: String?) {
        self.message = message
        self.branchLeftBehind = branchLeftBehind
        self.folderLeftBehind = folderLeftBehind
    }
}

/// Runs `git worktree add`, the only Stellwerk git call that changes a repo. It is a normal checkout: the repo's
/// hooks and filters run as with a manual call.
public struct WorktreeCreator: Sendable {
    public static let timeout: Duration = .seconds(600)
    static let lookupTimeout: Duration = .seconds(10)

    let git: GitTool

    public init(git: GitTool) {
        self.git = git
    }

    /// The folder the session continues in: `<path>/<prefix>` when it exists, else `<path>`.
    public func create(plan: WorktreePlan, location: GitLocation) -> Result<String, WorktreeCreateFailure> {
        let result = git.run(["-C", location.toplevel, "worktree", "add", "-b", plan.branch, plan.path, "HEAD"],
                             environment: ["GIT_TERMINAL_PROMPT": "0"], timeout: Self.timeout)
        guard let result, result.result.exitStatus == 0 else {
            let folderExists = FileManager.default.fileExists(atPath: plan.path)
            return .failure(WorktreeCreateFailure(
                message: result.map { GitLocator.text($0.stderr) },
                branchLeftBehind: branchExists(plan.branch, location: location) ? plan.branch : nil,
                folderLeftBehind: folderExists ? plan.path : nil
            ))
        }
        let path = ProjectPath.standardize(plan.path)
        guard !location.prefix.isEmpty else { return .success(path) }
        let subfolder = (path as NSString).appendingPathComponent(location.prefix)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: subfolder, isDirectory: &isDirectory), isDirectory.boolValue else {
            return .success(path)
        }
        return .success(ProjectPath.standardize(subfolder))
    }

    /// Whether the local branch `name` exists (`git rev-parse --verify`); false when git gives no answer.
    public func branchExists(_ name: String, location: GitLocation) -> Bool {
        git.run(["-C", location.toplevel] + ReadOnlyGit.config + ["rev-parse", "-q", "--verify", "refs/heads/" + name],
                environment: ReadOnlyGit.environment(emptyTree: location.emptyTree), timeout: Self.lookupTimeout)?
            .result.exitStatus == 0
    }
}
