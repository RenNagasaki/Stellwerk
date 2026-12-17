import Foundation

/// Claude Code's terminal title (OSC 0/2) as a session name. Recorded shapes in docs/m0-spike.md, "M2 T0":
/// `✳ <title>` when idle, `◐ <title>` / `◑ <title>` while busy, `Claude Code` before the first task title.
public enum TerminalTitle {
    public static let genericTitles: Set<String> = ["Claude Code"]

    /// The task title without the leading status glyphs; nil for an empty or generic title.
    public static func parse(_ raw: String) -> String? {
        let title = raw.drop(while: isGlyphOrSpace).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, !genericTitles.contains(title) else { return nil }
        return title
    }

    // Punctuation is kept so a title that starts with a quote or bracket stays whole.
    private static func isGlyphOrSpace(_ character: Character) -> Bool {
        character.unicodeScalars.allSatisfy { scalar in
            let properties = scalar.properties
            switch properties.generalCategory {
            case .mathSymbol, .currencySymbol, .modifierSymbol, .otherSymbol, .spaceSeparator, .control,
                 .format, .nonspacingMark, .enclosingMark:
                return true
            default:
                return properties.isWhitespace || properties.isVariationSelector
            }
        }
    }
}
