import Foundation
@testable import Stellwerk
import StellwerkCore
import Synchronization

/// Plays git for folders below the registered repo roots: locating, snapshots and diffs answer with fixed
/// output, so tests decide what git reports, whether it fails and when it finishes. Diffs and snapshots can be
/// held until `release`.
final class FakeGitRunner: ErrorReportingCommandRunning {
    struct Diff: Equatable {
        /// Folder of the `-C` argument.
        let folder: String
        let isTotals: Bool
        /// The tree compared with: a baseline tree, `HEAD^{tree}` or the empty tree.
        let old: String
    }

    static let baselineTree = String(repeating: "c", count: 40)
    static let headTree = String(repeating: "b", count: 40)

    private struct State {
        var repos: [String: Bool] = [:]
        var numstat = "3\t1\tSources/App.swift\u{0}"
        var unified = """
        diff --git a/Sources/App.swift b/Sources/App.swift
        --- a/Sources/App.swift
        +++ b/Sources/App.swift
        @@ -1,2 +1,4 @@
         let a = 1
        -let b = 2
        +let b = 3
        +let c = 4
        +let d = 5

        """
        var diffFailure: String?
        var snapshotFailuresLeft = 0
        var holdDiffs = false
        var holdSnapshots = false
        var holdWorktree = false
        var holdLocate = false
        var diffs: [Diff] = []
        var running = 0
        var maxRunning = 0
        var runningPerFolder: [String: Int] = [:]
        var maxRunningPerFolder = 0
        var snapshots = 0
        var worktreeFailure: String?
        var worktreeAdds: [[String]] = []
    }

    private let state = Mutex(State())
    private let held = NSCondition()

    /// `folder` and every folder below it form one repo whose toplevel is `folder`.
    func addRepo(_ folder: URL, hasCommit: Bool = true) {
        state.withLock { $0.repos[ProjectPath.standardize(folder.path)] = hasCommit }
    }

    func setNumstat(_ text: String) {
        state.withLock { $0.numstat = text }
    }

    func setUnified(_ text: String) {
        state.withLock { $0.unified = text }
    }

    func setDiffFailure(_ message: String?) {
        state.withLock { $0.diffFailure = message }
    }

    /// The next `count` snapshots (`add -A`) fail; later ones, also those of diffs, work.
    func failSnapshots(_ count: Int) {
        state.withLock { $0.snapshotFailuresLeft = count }
    }

    func setWorktreeFailure(_ message: String?) {
        state.withLock { $0.worktreeFailure = message }
    }

    func hold(diffs: Bool = false, snapshots: Bool = false, worktree: Bool = false, locate: Bool = false) {
        state.withLock {
            $0.holdDiffs = diffs
            $0.holdSnapshots = snapshots
            $0.holdWorktree = worktree
            $0.holdLocate = locate
        }
    }

    /// Lets every held call finish and holds no more.
    func release() {
        state.withLock {
            $0.holdDiffs = false
            $0.holdSnapshots = false
            $0.holdWorktree = false
            $0.holdLocate = false
        }
        held.lock()
        held.broadcast()
        held.unlock()
    }

    var diffs: [Diff] { state.withLock { $0.diffs } }
    var totalsCount: Int { state.withLock { $0.diffs.filter(\.isTotals).count } }
    var running: Int { state.withLock { $0.running } }
    var maxRunning: Int { state.withLock { $0.maxRunning } }
    /// The most diffs that ever ran at once in one folder.
    var maxRunningPerFolder: Int { state.withLock { $0.maxRunningPerFolder } }
    var snapshots: Int { state.withLock { $0.snapshots } }
    var worktreeAdds: [[String]] { state.withLock { $0.worktreeAdds } }

    func run(executable: String, arguments: [String], environment: [String: String], timeout: Duration) -> CommandResult? {
        runCapturingStderr(
            executable: executable, arguments: arguments, environment: environment, timeout: timeout,
            maxStdout: CapturedResult.defaultMaxStdout, maxStderr: CapturedResult.defaultMaxStderr
        )?.result
    }

    func runCapturingStderr(
        executable: String,
        arguments: [String],
        environment: [String: String],
        timeout: Duration,
        maxStdout: Int,
        maxStderr: Int
    ) -> CapturedResult? {
        if arguments == ["--version"] {
            return Self.output("git version 2.54.0\n")
        }
        if arguments.contains("--show-toplevel") {
            waitWhileHeld { $0.holdLocate }
        }
        var folder = ""
        var rest: [String] = []
        var index = 0
        while index < arguments.count {
            let argument = arguments[index]
            if argument == "-C" || argument == "-c" {
                if argument == "-C", index + 1 < arguments.count { folder = arguments[index + 1] }
                index += 2
                continue
            }
            if argument == "--literal-pathspecs" {
                index += 1
                continue
            }
            rest = Array(arguments[index...])
            break
        }
        guard let (root, hasCommit) = repo(containing: folder) else {
            return Self.output("", status: 128, stderr: "fatal: not a git repository\n")
        }
        switch rest.first {
        case "rev-parse":
            if rest.contains("--show-toplevel") {
                let standardized = ProjectPath.standardize(folder)
                let prefix = standardized == root ? "" : String(standardized.dropFirst(root.count + 1)) + "/"
                return Self.output("\(root)\n\(root)/.git\n\(root)/.git\n\(prefix)\n")
            }
            if rest.last == "HEAD" {
                return hasCommit ? Self.output(String(repeating: "a", count: 40) + "\n") : Self.output("", status: 1)
            }
            if rest.last == "HEAD^{tree}" {
                return Self.output(Self.headTree + "\n")
            }
            return Self.output("", status: 1)
        case "hash-object":
            return Self.output("4b825dc642cb6eb9a060e54bf8d69288fbee4904\n")
        case "symbolic-ref":
            return Self.output("main\n")
        case "add":
            let fails = state.withLock { state -> Bool in
                state.snapshots += 1
                guard state.snapshotFailuresLeft > 0 else { return false }
                state.snapshotFailuresLeft -= 1
                return true
            }
            waitWhileHeld { $0.holdSnapshots }
            return fails ? Self.output("", status: 128, stderr: "fatal: snapshot failed\n") : Self.output("")
        case "write-tree":
            return Self.output(Self.baselineTree + "\n")
        case "diff":
            let isTotals = rest.contains("--numstat")
            let separator = rest.firstIndex(of: "--") ?? rest.endIndex
            let old = separator >= 2 ? rest[separator - 2] : ""
            let key = ProjectPath.standardize(folder)
            let failure = state.withLock { state -> String? in
                state.diffs.append(Diff(folder: key, isTotals: isTotals, old: old))
                state.running += 1
                state.maxRunning = max(state.maxRunning, state.running)
                state.runningPerFolder[key, default: 0] += 1
                state.maxRunningPerFolder = max(state.maxRunningPerFolder, state.runningPerFolder[key] ?? 0)
                return state.diffFailure
            }
            waitWhileHeld { $0.holdDiffs }
            let (numstat, unified) = state.withLock { state -> (String, String) in
                state.running -= 1
                state.runningPerFolder[key, default: 1] -= 1
                return (state.numstat, state.unified)
            }
            if let failure {
                return Self.output("", status: 128, stderr: failure)
            }
            return Self.output(isTotals ? numstat : unified)
        case "worktree":
            let failure = state.withLock { state -> String? in
                state.worktreeAdds.append(rest)
                return state.worktreeFailure
            }
            waitWhileHeld { $0.holdWorktree }
            if let failure {
                return Self.output("", status: 128, stderr: failure)
            }
            if rest.count >= 5 {
                try? FileManager.default.createDirectory(atPath: rest[4], withIntermediateDirectories: true)
            }
            return Self.output("")
        default:
            return Self.output("", status: 1)
        }
    }

    private func repo(containing folder: String) -> (root: String, hasCommit: Bool)? {
        let standardized = ProjectPath.standardize(folder)
        return state.withLock { state in
            state.repos.first { ProjectPath.isInside(standardized, folder: $0.key) }.map { ($0.key, $0.value) }
        }
    }

    private func waitWhileHeld(_ isHeld: (State) -> Bool) {
        held.lock()
        defer { held.unlock() }
        while state.withLock({ isHeld($0) }) {
            held.wait(until: Date().addingTimeInterval(0.05))
        }
    }

    private static func output(_ stdout: String, status: Int32 = 0, stderr: String = "") -> CapturedResult {
        CapturedResult(
            result: CommandResult(exitStatus: status, stdout: Data(stdout.utf8)),
            stderr: Data(stderr.utf8),
            stdoutTruncated: false
        )
    }
}

/// A real git repo inside a harness folder; setup commands never read the user's git config. The stub's own
/// files are excluded through `.git/info/exclude`.
struct TestRepo {
    let folder: URL
    private let runner = SpawnCommandRunner()

    static let environment = [
        "PATH": "/usr/bin:/bin:/opt/homebrew/bin:/usr/local/bin",
        "HOME": "/nonexistent",
        "GIT_CONFIG_GLOBAL": "/dev/null",
        "GIT_CONFIG_NOSYSTEM": "1",
    ]

    /// `git init -b main`, the stub files excluded, `files` committed.
    init(_ folder: URL, files: [String: String]) throws {
        self.folder = folder
        try git(["init", "-q", "-b", "main"])
        let exclude = folder.appendingPathComponent(".git/info/exclude")
        try FileManager.default.createDirectory(at: exclude.deletingLastPathComponent(), withIntermediateDirectories: true)
        try (StubClaude.ownFiles.joined(separator: "\n") + "\n").write(to: exclude, atomically: true, encoding: .utf8)
        for (path, text) in files {
            try write(path, text)
        }
        try git(["add", "-A"])
        try git(["commit", "-q", "-m", "initial"])
    }

    func write(_ path: String, _ text: String) throws {
        let url = folder.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    @discardableResult
    func git(_ arguments: [String]) throws -> String {
        let identity = ["-c", "user.name=Stellwerk Test", "-c", "user.email=test@example.org", "-c", "commit.gpgsign=false"]
        guard let result = runner.runCapturingStderr(
            executable: "/usr/bin/git", arguments: ["-C", folder.path] + identity + arguments,
            environment: Self.environment, timeout: .seconds(60)
        ) else { throw WaitTimeout(description: "git \(arguments) did not finish") }
        guard result.result.exitStatus == 0 else {
            throw WaitTimeout(description: "git \(arguments): " + String(decoding: result.stderr, as: UTF8.self))
        }
        return String(decoding: result.result.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
