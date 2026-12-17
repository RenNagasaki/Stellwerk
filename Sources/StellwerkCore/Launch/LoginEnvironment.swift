import Foundation

/// The environment of the user's login shell, read once at app start so `claude` finds the same `PATH` as in
/// a terminal.
public enum LoginEnvironment {
    public static let sentinel = "\0STELLWERK-ENV\0"
    public static let fallbackShell = "/bin/zsh"
    public static let timeout: Duration = .seconds(10)

    /// Shell and arguments: `$SHELL -l -i -c 'printf "\0STELLWERK-ENV\0"; env -0'`.
    public static func command(shell: String?) -> (executable: String, arguments: [String]) {
        let executable = shell.flatMap { $0.hasPrefix("/") ? $0 : nil } ?? fallbackShell
        return (executable, ["-l", "-i", "-c", #"printf "\0STELLWERK-ENV\0"; env -0"#])
    }

    /// The variables after the sentinel; nil when the sentinel is missing.
    public static func parse(shellOutput: Data) -> [String: String]? {
        let marker = Data(sentinel.utf8)
        guard let range = shellOutput.range(of: marker) else { return nil }
        return parseNulSeparated(shellOutput[range.upperBound...])
    }

    /// Parses `env -0` output: `NAME=value` entries separated by NUL; values may contain `=` and newlines.
    public static func parseNulSeparated(_ data: Data) -> [String: String] {
        var result: [String: String] = [:]
        for entry in data.split(separator: 0, omittingEmptySubsequences: true) {
            guard let text = String(data: Data(entry), encoding: .utf8),
                  let equals = text.firstIndex(of: "="),
                  equals != text.startIndex
            else { continue }
            result[String(text[..<equals])] = String(text[text.index(after: equals)...])
        }
        return result
    }

    /// Runs the login shell; on failure, missing sentinel or timeout returns `fallback`.
    public static func read(
        fallback: [String: String] = ProcessInfo.processInfo.environment,
        runner: CommandRunning = SpawnCommandRunner(),
        timeout: Duration = LoginEnvironment.timeout
    ) -> [String: String] {
        let (executable, arguments) = command(shell: fallback["SHELL"])
        guard let result = runner.run(executable: executable, arguments: arguments, environment: fallback, timeout: timeout),
              let environment = parse(shellOutput: result.stdout),
              !environment.isEmpty
        else { return fallback }
        return environment
    }

    /// `read` off the caller's thread.
    public static func load(
        fallback: [String: String] = ProcessInfo.processInfo.environment,
        runner: CommandRunning = SpawnCommandRunner(),
        timeout: Duration = LoginEnvironment.timeout
    ) async -> [String: String] {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: read(fallback: fallback, runner: runner, timeout: timeout))
            }
        }
    }
}
