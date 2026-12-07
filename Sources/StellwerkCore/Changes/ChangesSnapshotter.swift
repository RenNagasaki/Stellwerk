import Foundation

public enum ChangesError: Error, Equatable, Sendable {
    case filtersInInfoAttributes
    /// The baseline's snapshot folder is gone.
    case baselineMissing
    /// git did not start or did not finish in time.
    case gitDidNotFinish
    /// git failed; its stderr as is (localized by git).
    case gitFailed(String)
}

/// Writes a tree of the working tree (tracked and untracked, not ignored) whose objects go only into Stellwerk's
/// snapshot folder. The repo's index is copied; nothing inside the project or its git directory is written.
public struct ChangesSnapshotter: Sendable {
    public static let timeout: Duration = .seconds(60)

    let git: GitTool

    public init(git: GitTool) {
        self.git = git
    }

    /// Objects go to `<snapshotsRoot>/<objectsID>/objects`; the temporary index to `<snapshotsRoot>/<id>/index`.
    /// Nil when the snapshot cannot be taken.
    public func snapshot(
        location: GitLocation, snapshotsRoot: String, id: String, objectsID: String, takenAt: Date? = nil
    ) -> ChangesBaseline? {
        guard case .success(let tree) = writeTree(location: location, snapshotsRoot: snapshotsRoot, id: id,
                                                  objectsID: objectsID)
        else { return nil }
        return ChangesBaseline(snapshotID: objectsID, tree: tree, workingRoot: location.toplevel, takenAt: takenAt)
    }

    static func objectsFolder(snapshotsRoot: String, objectsID: String) -> String {
        ((snapshotsRoot as NSString).appendingPathComponent(objectsID) as NSString).appendingPathComponent("objects")
    }

    /// The environment of every call that reads snapshot objects: the repo's objects only as an alternate.
    static func environment(location: GitLocation, objectsFolder: String) -> [String: String] {
        ReadOnlyGit.environment(emptyTree: location.emptyTree).merging([
            "GIT_OBJECT_DIRECTORY": objectsFolder,
            "GIT_ALTERNATE_OBJECT_DIRECTORIES": (location.commonDir as NSString).appendingPathComponent("objects"),
        ]) { _, new in new }
    }

    func writeTree(location: GitLocation, snapshotsRoot: String, id: String, objectsID: String) -> Result<String, ChangesError> {
        if GitLocator.infoAttributesConfigureFilters(commonDir: location.commonDir) {
            return .failure(.filtersInInfoAttributes)
        }
        let fileManager = FileManager.default
        let indexFolder = (snapshotsRoot as NSString).appendingPathComponent(id)
        let objectsRoot = (snapshotsRoot as NSString).appendingPathComponent(objectsID)
        let objectsFolder = Self.objectsFolder(snapshotsRoot: snapshotsRoot, objectsID: objectsID)
        let createdObjects = !fileManager.fileExists(atPath: objectsRoot)
        let index = (indexFolder as NSString).appendingPathComponent("index")

        var succeeded = false
        defer {
            try? fileManager.removeItem(atPath: index)
            try? fileManager.removeItem(atPath: index + ".lock")
            if id != objectsID { try? fileManager.removeItem(atPath: indexFolder) }
            if !succeeded && createdObjects { try? fileManager.removeItem(atPath: objectsRoot) }
        }
        do {
            try fileManager.createDirectory(atPath: indexFolder, withIntermediateDirectories: true)
            try fileManager.createDirectory(atPath: objectsFolder, withIntermediateDirectories: true)
            try? fileManager.removeItem(atPath: index)
            let repoIndex = (location.gitDir as NSString).appendingPathComponent("index")
            if fileManager.fileExists(atPath: repoIndex) {
                try fileManager.copyItem(atPath: repoIndex, toPath: index)
            }
        } catch {
            return .failure(.gitFailed(error.localizedDescription))
        }

        var environment = Self.environment(location: location, objectsFolder: objectsFolder)
        environment["GIT_INDEX_FILE"] = index
        let prefix = ["-C", location.toplevel] + ReadOnlyGit.config

        guard let add = git.run(prefix + ["add", "-A", "--ignore-errors"], environment: environment,
                                timeout: Self.timeout)
        else { return .failure(.gitDidNotFinish) }
        // --ignore-errors exits 1 after skipping unreadable files; the rest is still in the index.
        guard add.result.exitStatus == 0 || add.result.exitStatus == 1 else {
            return .failure(.gitFailed(GitLocator.text(add.stderr)))
        }
        guard let written = git.run(prefix + ["write-tree"], environment: environment, timeout: Self.timeout) else {
            return .failure(.gitDidNotFinish)
        }
        guard written.result.exitStatus == 0, let tree = GitLocator.objectID(written.result.stdout) else {
            return .failure(.gitFailed(GitLocator.text(written.stderr)))
        }
        succeeded = true
        return .success(tree)
    }
}
