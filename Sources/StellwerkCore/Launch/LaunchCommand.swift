import Darwin
import Foundation

public enum LaunchCommandError: Error, Equatable {
    case claudeNotFound(searchPath: String)
}

/// How a session's `claude` process is started: `claude --session-id <token> --settings <file>` with the login
/// environment.
public struct LaunchCommand: Equatable, Sendable {
    public let executable: String
    /// Arguments after argv[0].
    public let arguments: [String]
    public let environment: [String: String]

    public var argv: [String] { [executable] + arguments }

    /// `KEY=value` entries sorted by key, the form SwiftTerm's `startProcess` takes.
    public var environmentList: [String] {
        environment.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }
    }

    /// Without a settings path the session runs unobserved (no hooks, the user's own status line untouched).
    public static func make(token: String, settingsPath: String?, environment: [String: String]) throws -> LaunchCommand {
        let searchPath = environment["PATH"] ?? ""
        guard let claude = resolve("claude", searchPath: searchPath) else {
            throw LaunchCommandError.claudeNotFound(searchPath: searchPath)
        }
        var launchEnvironment = environment
        launchEnvironment["TERM"] = "xterm-256color"
        launchEnvironment["COLORTERM"] = "truecolor"
        if (launchEnvironment["LANG"] ?? "").isEmpty {
            launchEnvironment["LANG"] = "en_US.UTF-8"
        }
        return LaunchCommand(
            executable: claude,
            arguments: ["--session-id", token] + (settingsPath.map { ["--settings", $0] } ?? []),
            environment: launchEnvironment
        )
    }

    /// First executable regular file named `name` in the absolute entries of `searchPath`.
    public static func resolve(_ name: String, searchPath: String) -> String? {
        for entry in searchPath.split(separator: ":") where entry.hasPrefix("/") {
            let candidate = (String(entry) as NSString).appendingPathComponent(name)
            var info = stat()
            guard stat(candidate, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, access(candidate, X_OK) == 0 else {
                continue
            }
            return candidate
        }
        return nil
    }
}
