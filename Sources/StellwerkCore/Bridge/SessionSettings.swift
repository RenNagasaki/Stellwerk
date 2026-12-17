import Foundation

/// Builds the per-session settings file passed with `--settings`: report-only hooks in exec form for every
/// subscribed event and the status line wrapper.
public enum SessionSettings {
    public static let hookTimeoutSeconds = 5

    public static func make(
        helperPath: String,
        socketPath: String,
        token: String,
        userStatusLine: StatusLineSetting?
    ) throws -> Data {
        let hook: [String: Any] = [
            "type": "command",
            "command": helperPath,
            "args": ["hook", "--socket", socketPath, "--launch", token],
            "timeout": hookTimeoutSeconds,
        ]
        var hooks: [String: Any] = [:]
        for name in SubscribedHookEvents.names {
            var group: [String: Any] = ["hooks": [hook]]
            if SubscribedHookEvents.withMatcher.contains(name) {
                group["matcher"] = ""
            }
            hooks[name] = [group]
        }

        var statusLine = userStatusLine?.object ?? [:]
        statusLine["type"] = "command"
        statusLine["command"] = statusLineCommand(helperPath: helperPath, socketPath: socketPath, token: token)

        return try JSONSerialization.data(
            withJSONObject: ["hooks": hooks, "statusLine": statusLine],
            options: [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
        )
    }

    public static func statusLineCommand(helperPath: String, socketPath: String, token: String) -> String {
        "\(shellQuote(helperPath)) statusline --socket \(shellQuote(socketPath)) --launch \(shellQuote(token))"
    }

    /// POSIX single quotes; an embedded `'` becomes `'\''`.
    public static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
    }
}
