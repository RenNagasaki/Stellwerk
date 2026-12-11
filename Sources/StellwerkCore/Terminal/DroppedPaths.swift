/// The text a file drop on a terminal inserts: each path shell-escaped with backslashes, joined by one space, with
/// one trailing space. Paths holding a control character are left out, so a drop can never press Return.
public enum DroppedPaths {
    static let unescaped: Set<Character> = ["_", ".", "/", "-", "+", ",", "@", ":", "%", "="]

    /// nil when no path is left to insert.
    public static func text(for paths: [String]) -> String? {
        let escaped = paths.filter { !$0.isEmpty && !containsControlCharacter($0) }.map(escape)
        guard !escaped.isEmpty else { return nil }
        return escaped.joined(separator: " ") + " "
    }

    static func escape(_ path: String) -> String {
        var result = ""
        for character in path {
            if !(character.isLetter || character.isNumber || unescaped.contains(character)) {
                result.append("\\")
            }
            result.append(character)
        }
        return result
    }

    static func containsControlCharacter(_ path: String) -> Bool {
        path.unicodeScalars.contains { $0.properties.generalCategory == .control }
    }
}
