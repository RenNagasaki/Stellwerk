import CryptoKit
import Foundation
import StellwerkCore
import Testing

struct GitFixtureError: Error, CustomStringConvertible {
    let description: String
}

/// A temp folder with real git repos. Setup commands never read the user's git config; the code under test gets a
/// login environment whose `HOME` is a temp folder and whose `GIT_*` variables must be ignored.
final class GitFixture {
    let root: String
    let home: String
    let projects: String
    let snapshots: String
    let tool: GitTool
    let loginEnvironment: [String: String]
    private let setupEnvironment: [String: String]
    private let runner = SpawnCommandRunner()

    init() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("stellwerk-git-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        root = ProjectPath.standardize(base.path)
        home = (root as NSString).appendingPathComponent("home")
        projects = (root as NSString).appendingPathComponent("projects")
        snapshots = (root as NSString).appendingPathComponent("snapshots")
        for folder in [home, projects, snapshots] {
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        }
        let path = (ProcessInfo.processInfo.environment["PATH"] ?? "") + ":/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        loginEnvironment = [
            "PATH": path,
            "HOME": home,
            "LANG": "en_US.UTF-8",
            "GIT_DIR": "/nonexistent/stellwerk-test",
            "GIT_WORK_TREE": "/nonexistent/stellwerk-test",
            "GIT_INDEX_FILE": "/nonexistent/stellwerk-test/index",
            "GIT_OBJECT_DIRECTORY": "/nonexistent/stellwerk-test/objects",
        ]
        guard case .ready(let resolved) = GitTool.resolve(loginEnvironment: loginEnvironment) else {
            throw GitFixtureError(description: "git >= 2.45 is required on PATH for these tests")
        }
        tool = resolved
        setupEnvironment = [
            "PATH": path,
            "HOME": home,
            "GIT_CONFIG_GLOBAL": "/dev/null",
            "GIT_CONFIG_NOSYSTEM": "1",
        ]
    }

    deinit {
        try? FileManager.default.removeItem(atPath: root)
    }

    func path(_ relative: String) -> String {
        (projects as NSString).appendingPathComponent(relative)
    }

    /// Runs a setup git command in `folder` (relative to `projects`) and returns its trimmed stdout.
    @discardableResult
    func git(_ arguments: [String], in folder: String) throws -> String {
        let identity = ["-c", "user.name=Stellwerk Test", "-c", "user.email=test@example.org", "-c", "commit.gpgsign=false"]
        guard let result = runner.runCapturingStderr(
            executable: tool.executable, arguments: ["-C", path(folder)] + identity + arguments,
            environment: setupEnvironment, timeout: .seconds(60)
        ) else { throw GitFixtureError(description: "git \(arguments) did not finish") }
        guard result.result.exitStatus == 0 else {
            throw GitFixtureError(description: "git \(arguments): " + String(decoding: result.stderr, as: UTF8.self))
        }
        return String(decoding: result.result.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func initRepo(_ folder: String, objectFormat: String? = nil) throws {
        try FileManager.default.createDirectory(atPath: path(folder), withIntermediateDirectories: true)
        try git(["init", "-q", "-b", "main"] + (objectFormat.map { ["--object-format=" + $0] } ?? []), in: folder)
    }

    func commitAll(_ folder: String, _ message: String = "commit") throws {
        try git(["add", "-A"], in: folder)
        try git(["commit", "-q", "-m", message], in: folder)
    }

    func write(_ relative: String, _ text: String) throws {
        try write(relative, Data(text.utf8))
    }

    func write(_ relative: String, _ data: Data) throws {
        let target = path(relative)
        try FileManager.default.createDirectory(
            atPath: (target as NSString).deletingLastPathComponent, withIntermediateDirectories: true
        )
        try data.write(to: URL(fileURLWithPath: target))
    }

    func remove(_ relative: String) throws {
        try FileManager.default.removeItem(atPath: path(relative))
    }

    func move(_ from: String, _ to: String) throws {
        try FileManager.default.moveItem(atPath: path(from), toPath: path(to))
    }

    func exists(_ absolute: String) -> Bool {
        FileManager.default.fileExists(atPath: absolute)
    }

    func locate(_ folder: String) throws -> GitLocation {
        switch GitLocator.locate(folder: path(folder), git: .ready(tool)) {
        case .repo(let location): return location
        case let other: throw GitFixtureError(description: "not located: \(other)")
        }
    }

    /// Relative path -> sha256 of the content (or link target) of every file below `projects`, `.git` included.
    func checksums() throws -> [String: String] {
        var result: [String: String] = [:]
        let base = URL(fileURLWithPath: projects)
        guard let enumerator = FileManager.default.enumerator(atPath: projects) else {
            throw GitFixtureError(description: "cannot list \(projects)")
        }
        for case let relative as String in enumerator {
            let url = base.appendingPathComponent(relative)
            let values = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])
            if values.isSymbolicLink == true {
                result[relative] = "link:" + (try FileManager.default.destinationOfSymbolicLink(atPath: url.path))
            } else if values.isRegularFile == true {
                let digest = SHA256.hash(data: try Data(contentsOf: url))
                result[relative] = digest.map { String(format: "%02x", $0) }.joined()
            }
        }
        return result
    }

    /// Runs `body` and checks that no file below `projects` was created, deleted or changed in content.
    func expectUnchanged<T>(
        _ body: () throws -> T, sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> T {
        let before = try checksums()
        let value = try body()
        let after = try checksums()
        #expect(Set(after.keys).subtracting(before.keys).sorted() == [], "created", sourceLocation: sourceLocation)
        #expect(Set(before.keys).subtracting(after.keys).sorted() == [], "deleted", sourceLocation: sourceLocation)
        #expect(before.filter { after[$0.key] != nil && after[$0.key] != $0.value }.keys.sorted() == [],
                "changed", sourceLocation: sourceLocation)
        #expect(after.keys.filter { $0.hasSuffix(".lock") }.sorted() == [], "locks", sourceLocation: sourceLocation)
        return value
    }

    func snapshotFolders() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: snapshots).sorted()
    }
}
