import Foundation

/// The user's `git` with the environment every Stellwerk git call starts from.
public struct GitTool: Sendable {
    public static let minimumVersion = (major: 2, minor: 45)
    public static let fallbackExecutable = "/usr/bin/git"
    public static let xcodeSelect = "/usr/bin/xcode-select"
    static let probeTimeout: Duration = .seconds(10)

    public let executable: String
    /// The login environment without any `GIT_*` variable.
    public let environment: [String: String]
    let runner: ErrorReportingCommandRunning

    public init(executable: String, loginEnvironment: [String: String], runner: ErrorReportingCommandRunning) {
        self.executable = executable
        self.environment = Self.withoutGitVariables(loginEnvironment)
        self.runner = runner
    }

    /// `git` on the login `PATH`, else `/usr/bin/git` only when `xcode-select -p` succeeds (otherwise the shim
    /// would open the Command Line Tools installer), then the version gate.
    public static func resolve(
        loginEnvironment: [String: String],
        runner: ErrorReportingCommandRunning = SpawnCommandRunner()
    ) -> GitToolResolution {
        let cleanEnvironment = withoutGitVariables(loginEnvironment)
        let executable: String
        if let found = LaunchCommand.resolve("git", searchPath: cleanEnvironment["PATH"] ?? "") {
            executable = found
        } else {
            guard let probe = runner.runCapturingStderr(
                executable: xcodeSelect, arguments: ["-p"], environment: cleanEnvironment, timeout: probeTimeout
            ), probe.result.exitStatus == 0 else { return .unavailable }
            executable = fallbackExecutable
        }
        guard let output = runner.runCapturingStderr(
            executable: executable, arguments: ["--version"], environment: cleanEnvironment, timeout: probeTimeout
        ), output.result.exitStatus == 0 else { return .unavailable }
        let text = String(decoding: output.result.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        let version = parseVersion(text) ?? text
        guard isSupported(version) else { return .tooOld(version: version) }
        return .ready(GitTool(executable: executable, loginEnvironment: cleanEnvironment, runner: runner))
    }

    /// "git version 2.54.0 (Apple Git-154)" -> "2.54.0".
    public static func parseVersion(_ output: String) -> String? {
        let prefix = "git version "
        guard output.hasPrefix(prefix) else { return nil }
        let rest = output.dropFirst(prefix.count)
        let version = rest.prefix { !$0.isWhitespace }
        return version.isEmpty ? nil : String(version)
    }

    public static func isSupported(_ version: String) -> Bool {
        let numbers = version.split(separator: ".").prefix(2).map { Int($0.prefix { $0.isNumber }) }
        guard numbers.count == 2, let major = numbers[0], let minor = numbers[1] else { return false }
        return major > minimumVersion.major || (major == minimumVersion.major && minor >= minimumVersion.minor)
    }

    public static func withoutGitVariables(_ environment: [String: String]) -> [String: String] {
        environment.filter { !$0.key.hasPrefix("GIT_") }
    }

    func run(
        _ arguments: [String],
        environment overrides: [String: String] = [:],
        timeout: Duration,
        maxStdout: Int = CapturedResult.defaultMaxStdout
    ) -> CapturedResult? {
        runner.runCapturingStderr(
            executable: executable, arguments: arguments,
            environment: environment.merging(overrides) { _, override in override },
            timeout: timeout, maxStdout: maxStdout, maxStderr: CapturedResult.defaultMaxStderr
        )
    }
}

public enum GitToolResolution: Sendable {
    case ready(GitTool)
    case unavailable
    case tooOld(version: String)
}

/// The overrides that keep snapshot and diff calls read-only towards the repo (M5 T0).
enum ReadOnlyGit {
    static let config = [
        "-c", "core.fsmonitor=false",
        "-c", "core.untrackedCache=false",
        "-c", "core.splitIndex=false",
        "-c", "core.quotepath=off",
        "-c", "core.attributesFile=/dev/null",
        "-c", "core.autocrlf=false",
        "-c", "core.safecrlf=false",
    ]

    /// Without `emptyTree` the repo's `.gitattributes` would still apply; only locating runs without it.
    static func environment(emptyTree: String?) -> [String: String] {
        var environment = [
            "GIT_ATTR_NOSYSTEM": "1",
            "GIT_NO_LAZY_FETCH": "1",
            "GIT_OPTIONAL_LOCKS": "0",
            "GIT_TERMINAL_PROMPT": "0",
        ]
        if let emptyTree { environment["GIT_ATTR_SOURCE"] = emptyTree }
        return environment
    }
}
