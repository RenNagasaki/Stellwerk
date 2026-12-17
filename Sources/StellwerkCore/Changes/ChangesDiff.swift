import Foundation

public enum DiffBase: Equatable, Sendable {
    case baseline(ChangesBaseline)
    case lastCommit
}

/// Compares a fresh snapshot of the working tree with a baseline or with `HEAD`. Read-only towards the repo.
public struct ChangesDiff: Sendable {
    public static let maxFileDiffBytes = 2 * 1024 * 1024

    let git: GitTool
    let makeID: @Sendable () -> String

    public init(git: GitTool, makeID: @escaping @Sendable () -> String = { UUID().uuidString }) {
        self.git = git
        self.makeID = makeID
    }

    public func totals(from base: DiffBase, location: GitLocation, snapshotsRoot: String) throws(ChangesError) -> DiffTotals {
        let output = try compare(base, location: location, snapshotsRoot: snapshotsRoot,
                                 arguments: ["--raw", "--numstat", "-z"], paths: [], maxStdout: Int.max)
        return DiffTotals(files: NumstatParser.parse(output.result.stdout))
    }

    /// The unified diff of one changed file, at most `maxFileDiffBytes` of git's output and
    /// `UnifiedDiff.defaultMaxLines` lines. When the file no longer differs, `change` comes back without hunks.
    public func file(
        _ change: FileChange, from base: DiffBase, location: GitLocation, snapshotsRoot: String
    ) throws(ChangesError) -> FileDiff {
        let paths = change.oldPath.map { [$0, change.path] } ?? [change.path]
        let output = try compare(base, location: location, snapshotsRoot: snapshotsRoot,
                                 arguments: ["-U3"], paths: paths, maxStdout: Self.maxFileDiffBytes)
        let text = String(decoding: output.result.stdout, as: UTF8.self)
        guard !text.isEmpty else { return FileDiff(change: change, hunks: [], truncated: false) }
        let parsed = UnifiedDiff.parse(text)
        return FileDiff(change: parsed.change, hunks: parsed.hunks, truncated: parsed.truncated || output.stdoutTruncated)
    }

    private func compare(
        _ base: DiffBase,
        location: GitLocation,
        snapshotsRoot: String,
        arguments: [String],
        paths: [String],
        maxStdout: Int
    ) throws(ChangesError) -> CapturedResult {
        let currentID = "current-" + makeID()
        let objectsID: String
        switch base {
        case .baseline(let baseline):
            let folder = ChangesSnapshotter.objectsFolder(snapshotsRoot: snapshotsRoot, objectsID: baseline.snapshotID)
            guard FileManager.default.fileExists(atPath: folder) else { throw .baselineMissing }
            objectsID = baseline.snapshotID
        case .lastCommit:
            objectsID = currentID
        }
        defer {
            if case .lastCommit = base {
                try? FileManager.default.removeItem(atPath: (snapshotsRoot as NSString).appendingPathComponent(currentID))
            }
        }

        let snapshotter = ChangesSnapshotter(git: git)
        let newTree = try snapshotter.writeTree(location: location, snapshotsRoot: snapshotsRoot, id: currentID,
                                                objectsID: objectsID).get()
        let environment = ChangesSnapshotter.environment(
            location: location,
            objectsFolder: ChangesSnapshotter.objectsFolder(snapshotsRoot: snapshotsRoot, objectsID: objectsID)
        )
        let prefix = ["--literal-pathspecs", "-C", location.toplevel] + ReadOnlyGit.config

        let oldTree: String
        switch base {
        case .baseline(let baseline):
            oldTree = baseline.tree
        case .lastCommit:
            guard let head = git.run(prefix + ["rev-parse", "-q", "--verify", "HEAD^{tree}"], environment: environment,
                                     timeout: ChangesSnapshotter.timeout)
            else { throw .gitDidNotFinish }
            oldTree = head.result.exitStatus == 0 ? (GitLocator.objectID(head.result.stdout) ?? location.emptyTree)
                                                  : location.emptyTree
        }

        // The user's diff config must not change the format: prefixes, relative paths, submodule logs, colors.
        let diffArguments = prefix + [
            "diff", "--no-color", "--no-ext-diff", "--no-textconv", "--find-renames", "--no-relative",
            "--src-prefix=a/", "--dst-prefix=b/", "--submodule=short", "--ignore-submodules=none", "--no-abbrev",
        ] + arguments + [oldTree, newTree, "--"] + paths
        guard let diff = git.run(diffArguments, environment: environment, timeout: ChangesSnapshotter.timeout,
                                 maxStdout: maxStdout)
        else { throw .gitDidNotFinish }
        guard diff.result.exitStatus == 0 else { throw .gitFailed(GitLocator.text(diff.stderr)) }
        return diff
    }
}
