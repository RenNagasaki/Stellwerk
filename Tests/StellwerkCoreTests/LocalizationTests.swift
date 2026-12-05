import Foundation
import Testing

@Suite("Localization")
struct LocalizationTests {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()

    private static func strings(_ language: String) throws -> [String: String] {
        let url = root.appendingPathComponent("Support/\(language).lproj/Localizable.strings")
        let data = try Data(contentsOf: url)
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil)
        return try #require(plist as? [String: String])
    }

    /// Keys passed to `L10n.string("...")` and `L10n.format("...")` in the app sources.
    private static func usedKeys() throws -> Set<String> {
        let sources = root.appendingPathComponent("Sources/StellwerkApp")
        let files = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        let pattern = try NSRegularExpression(pattern: #"L10n\.(?:string|format)\(\s*"([^"]+)""#)
        var keys = Set<String>()
        for case let url as URL in files where url.pathExtension == "swift" {
            let text = try String(contentsOf: url, encoding: .utf8)
            let range = NSRange(text.startIndex..., in: text)
            for match in pattern.matches(in: text, range: range) {
                if let keyRange = Range(match.range(at: 1), in: text) {
                    keys.insert(String(text[keyRange]))
                }
            }
        }
        return keys
    }

    /// Conversion characters of the format specifiers, sorted, positions ignored.
    private static func specifiers(_ value: String) -> [String] {
        let pattern = try! NSRegularExpression(pattern: #"%(?:\d+\$)?(l{0,2}[@dDiuUxXoOfeEgGcCsSp])"#)
        let range = NSRange(value.startIndex..., in: value)
        return pattern.matches(in: value, range: range)
            .compactMap { Range($0.range(at: 1), in: value).map { String(value[$0]) } }
            .sorted()
    }

    @Test func englishAndGermanHaveTheSameKeys() throws {
        let english = try Self.strings("en")
        let german = try Self.strings("de")
        #expect(Set(english.keys).subtracting(german.keys) == [])
        #expect(Set(german.keys).subtracting(english.keys) == [])
    }

    @Test func noValueIsEmpty() throws {
        for language in ["en", "de"] {
            let empty = try Self.strings(language)
                .filter { $0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                .keys.sorted()
            #expect(empty == [], "\(language)")
        }
    }

    @Test func translationsKeepTheFormatSpecifiers() throws {
        let english = try Self.strings("en")
        let german = try Self.strings("de")
        let mismatched = english.keys.sorted().filter { key in
            Self.specifiers(english[key] ?? "") != Self.specifiers(german[key] ?? "")
        }
        #expect(mismatched == [])
        #expect(Self.specifiers(english["header.limit.accessibility"] ?? "") == ["@", "@", "@"])
    }

    @Test func everyKeyUsedInTheAppExistsAndNoneIsUnused() throws {
        let used = try Self.usedKeys()
        let defined = Set(try Self.strings("en").keys)
        #expect(used.contains("menu.newSession"))
        #expect(used.subtracting(defined).sorted() == [])
        #expect(defined.subtracting(used).sorted() == [])
    }
}
