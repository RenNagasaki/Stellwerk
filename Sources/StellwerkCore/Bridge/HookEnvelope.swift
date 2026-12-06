import Foundation

/// The reduced hook payload the helper forwards: the scalar fields of the subscribed events plus `tool_summary`
/// (tool input and tool response are dropped), long strings truncated.
/// `HookEvent.decode` reads it like a raw payload.
public enum HookEnvelope {
    public static let maxStringBytes = 4096

    public static let stringFields: Set<String> = [
        "session_id", "hook_event_name", "cwd", "permission_mode", "source", "tool_name", "tool_use_id",
        "notification_type", "message", "last_assistant_message", "error", "error_details", "reason",
        "trigger", "custom_instructions", "compact_summary", "model",
    ]

    public static let scalarFields: Set<String> = ["is_interrupt", "duration_ms"]

    /// Nil when the payload is not a JSON object.
    public static func make(from payload: Data) -> Data? {
        guard let object = try? JSONSerialization.jsonObject(with: payload) as? [String: Any] else { return nil }
        var envelope: [String: Any] = [:]
        for (key, value) in object {
            if stringFields.contains(key), let string = value as? String {
                envelope[key] = truncate(string)
            } else if scalarFields.contains(key), let number = value as? NSNumber {
                envelope[key] = number
            }
        }
        if let tool = object["tool_name"] as? String,
           let summary = ToolSummary.make(toolName: tool, toolInput: object["tool_input"] as? [String: Any]) {
            envelope["tool_summary"] = summary
        }
        return try? JSONSerialization.data(withJSONObject: envelope, options: [.sortedKeys])
    }

    /// Cuts on a character boundary so no multi-byte character is split.
    static func truncate(_ string: String, maxBytes: Int = maxStringBytes) -> String {
        guard string.utf8.count > maxBytes else { return string }
        var result = ""
        var used = 0
        for character in string {
            let size = character.utf8.count
            if used + size > maxBytes { break }
            result.append(character)
            used += size
        }
        return result
    }
}
