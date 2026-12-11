import Foundation

public enum SessionNaming {
    /// User name, else Claude Code's terminal title, else the last component of the launch folder.
    public static func displayName(userName: String?, claudeTitle: String?, folder: String) -> String {
        if let name = nonBlank(userName) { return name }
        if let title = nonBlank(claudeTitle) { return title }
        return ProjectLabels.lastComponent(of: folder)
    }

    /// The user name after a rename: blank input clears it; input equal to the shown name is not pinned
    /// (Claude's later titles keep showing) unless a user name was already set.
    public static func userName(current: String?, renamedTo input: String, shown: String) -> String? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return nil }
        if current == nil, trimmed == shown { return nil }
        return trimmed
    }

    /// `first`, else `numbered(2)`, `numbered(3)`, ... skipping names in `existing`.
    public static func nextGroupName(existing: [String], first: String, numbered: (Int) -> String) -> String {
        let names = Set(existing)
        if !names.contains(first) { return first }
        var number = 2
        while names.contains(numbered(number)) {
            number += 1
        }
        return numbered(number)
    }

    private static func nonBlank(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
}
