import Foundation

/// A user `statusLine` object: its `command` plus every other key (e.g. `padding`), kept as sorted JSON.
public struct StatusLineSetting: Equatable, Sendable {
    public let command: String
    public let objectJSON: Data

    /// Nil when the object has no non-empty string `command` or is not JSON-serializable.
    public init?(object: [String: Any]) {
        guard let command = object["command"] as? String,
              !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              JSONSerialization.isValidJSONObject(object),
              let json = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        else { return nil }
        self.command = command
        self.objectJSON = json
    }

    public var object: [String: Any] {
        (try? JSONSerialization.jsonObject(with: objectJSON) as? [String: Any]) ?? ["command": command]
    }

    /// A command that runs Stellwerk's own wrapper would call itself again; it counts as no status line.
    public static func isWrapper(_ command: String) -> Bool {
        command.range(of: #"stellwerk-bridge'?\s+statusline"#, options: .regularExpression) != nil
    }
}
