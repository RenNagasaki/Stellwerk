import Foundation
import Testing

@Suite("Localization")
struct LocalizationTests {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()

    private static let languages = ["en", "de"]

    private static func plist(_ language: String, _ file: String) throws -> Any {
        let url = root.appendingPathComponent("Support/\(language).lproj/\(file)")
        let data = try Data(contentsOf: url)
        return try PropertyListSerialization.propertyList(from: data, format: nil)
    }

    private static func strings(_ language: String) throws -> [String: String] {
        try #require(try plist(language, "Localizable.strings") as? [String: String])
    }

    /// The `one` and `other` forms of each counted string.
    private static func plurals(_ language: String) throws -> [String: [String: String]] {
        let entries = try #require(try plist(language, "Localizable.stringsdict") as? [String: [String: Any]])
        var result: [String: [String: String]] = [:]
        for (key, entry) in entries {
            let format = try #require(entry["NSStringLocalizedFormatKey"] as? String, "\(language) \(key)")
            let variable = try #require(
                format.firstMatch(of: /%#@([A-Za-z]+)@/).map { String($0.1) }, "\(language) \(key)"
            )
            let rule = try #require(entry[variable] as? [String: String], "\(language) \(key)")
            #expect(rule["NSStringFormatSpecTypeKey"] == "NSStringPluralRuleType", "\(language) \(key)")
            #expect(rule["NSStringFormatValueTypeKey"] == "ld", "\(language) \(key)")
            result[key] = rule.filter { $0.key == "one" || $0.key == "other" }
        }
        return result
    }

    /// Literal keys passed to the given `L10n` functions in the app sources.
    private static func usedKeys(_ functions: String) throws -> Set<String> {
        let sources = root.appendingPathComponent("Sources/StellwerkApp")
        let files = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        let pattern = try NSRegularExpression(pattern: #"L10n\.(?:\#(functions))\(\s*"([^"]+)""#)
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
        for language in Self.languages {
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
        #expect(Self.specifiers(english["limits.accessibility"] ?? "") == ["@", "@", "@"])
    }

    @Test func everyKeyUsedInTheAppExistsAndNoneIsUnused() throws {
        let used = try Self.usedKeys("string|format")
        let defined = Set(try Self.strings("en").keys)
        #expect(used.contains("menu.newProject"))
        #expect(used.subtracting(defined).sorted() == [])
        #expect(defined.subtracting(used).sorted() == [])
    }

    @Test func englishAndGermanPluralsHaveTheSameKeys() throws {
        let english = try Self.plurals("en")
        let german = try Self.plurals("de")
        #expect(!english.isEmpty)
        #expect(Set(english.keys).subtracting(german.keys).sorted() == [])
        #expect(Set(german.keys).subtracting(english.keys).sorted() == [])
    }

    @Test func everyPluralHasBothFormsWithOneCountSpecifier() throws {
        for language in Self.languages {
            for (key, forms) in try Self.plurals(language) {
                for form in ["one", "other"] {
                    let value = forms[form] ?? ""
                    #expect(!value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "\(language) \(key) \(form)")
                    #expect(Self.specifiers(value) == ["ld"], "\(language) \(key) \(form)")
                }
            }
        }
    }

    @Test func everyPluralKeyUsedInTheAppExistsAndNoneIsUnused() throws {
        let used = try Self.usedKeys("plural")
        let defined = Set(try Self.plurals("en").keys)
        #expect(used.contains("quit.title"))
        #expect(used.contains("history.offer.title"))
        #expect(used.subtracting(defined).sorted() == [])
        #expect(defined.subtracting(used).sorted() == [])
    }

    /// The continue prompt is a command line argument; even behind `--` it must never look like an option.
    @Test func continuePromptNeverStartsWithADash() throws {
        for language in Self.languages {
            let prompt = try #require(try Self.strings(language)["resume.continuePrompt"], "\(language)")
            #expect(!prompt.trimmingCharacters(in: .whitespaces).hasPrefix("-"), "\(language)")
            #expect(!prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "\(language)")
        }
        #expect(try Self.strings("en")["resume.continuePrompt"] == "Continue where you left off.")
        #expect(try Self.strings("de")["resume.continuePrompt"] == "Mach dort weiter, wo du aufgehört hast.")
    }

    @Test func noKeyIsBothAStringAndAPlural() throws {
        for language in Self.languages {
            let overlap = Set(try Self.strings(language).keys).intersection(try Self.plurals(language).keys)
            #expect(overlap.sorted() == [], "\(language)")
        }
    }
}
