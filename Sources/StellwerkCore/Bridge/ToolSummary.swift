import Foundation

/// A one-line hint at what a tool call works on, taken from its `tool_input` (field names as recorded in
/// docs/m0-spike.md, "M2 T0").
public enum ToolSummary {
    public static let maxBytes = 120

    /// Nil for tools without a known summary field and when that field is missing or blank.
    public static func make(toolName: String, toolInput: [String: Any]?) -> String? {
        guard let toolInput, let raw = field(of: toolName, in: toolInput) else { return nil }
        return firstLine(of: raw).map { HookEnvelope.truncate($0, maxBytes: maxBytes) }
    }

    /// The first line that is not blank, trimmed; nil when there is none.
    public static func firstLine(of text: String) -> String? {
        text.split(whereSeparator: \.isNewline)
            .lazy
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty }
    }

    private static func field(of toolName: String, in input: [String: Any]) -> String? {
        switch toolName {
        case "Bash": input["command"] as? String
        case "Read", "Edit", "Write": input["file_path"] as? String
        case "NotebookEdit": input["notebook_path"] as? String
        case "Grep", "Glob": input["pattern"] as? String
        case "WebFetch": input["url"] as? String
        case "Task", "Agent": input["description"] as? String
        case "AskUserQuestion":
            ((input["questions"] as? [Any])?.first as? [String: Any])?["question"] as? String
        default: nil
        }
    }
}
