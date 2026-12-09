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

    /// Plurals whose forms do not print the count as `%ld`: the count shown already formatted as argument 2
    /// (`%2$@ tokens`), or only the grammar depends on it.
    private static let pluralsWithOtherSpecifiers: [String: [String]] = [
        "header.tokens": ["@"],
        "notification.limit.resumes": ["@"],
        "notification.limit.manual": [],
    ]

    @Test func everyPluralHasBothFormsWithOneCountSpecifier() throws {
        for language in Self.languages {
            for (key, forms) in try Self.plurals(language) {
                for form in ["one", "other"] {
                    let value = forms[form] ?? ""
                    #expect(!value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "\(language) \(key) \(form)")
                    if let expected = Self.pluralsWithOtherSpecifiers[key] {
                        #expect(Self.specifiers(value) == expected, "\(language) \(key) \(form)")
                        #expect(!value.contains("%@") && !value.contains("%1$"), "\(language) \(key) \(form)")
                    } else {
                        #expect(Self.specifiers(value) == ["ld"], "\(language) \(key) \(form)")
                    }
                }
            }
        }
    }

    /// Keys whose integer is not a count, so no plural form depends on it.
    private static let integerSpecifierAllowlist: [String: String] = [
        "group.defaultNameNumbered": "a number that tells default group names apart",
        "status.error.exited": "a process exit code",
        "status.error.signal": "a signal number",
        "split.page": "page position and page total in \"2 / 5\", no word to inflect",
        "history.runningElsewhere": "a process id",
    ]

    @Test func integerSpecifiersOnlyInAllowlistedNonCountStrings() throws {
        let integer = try NSRegularExpression(pattern: #"%(?:\d+\$)?l{0,2}[dDiuUxXoO]"#)
        for language in Self.languages {
            let offending = try Self.strings(language).filter { _, value in
                integer.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)) != nil
            }
            #expect(Set(offending.keys).subtracting(Self.integerSpecifierAllowlist.keys).sorted() == [], "\(language)")
        }
        let english = try Self.strings("en")
        #expect(Self.integerSpecifierAllowlist.keys.filter { english[$0] == nil }.sorted() == [])
    }

    /// Calls whose string literal argument is shown to the user as is.
    private static let userTextCalls = [
        "Text(\"", "Button(\"", "Label(\"", "TextField(\"", ".help(\"", "Toggle(\"", "Picker(\"", "Menu(\"",
        "messageText = \"", "informativeText = \"", "title: \"", ".accessibilityLabel(\"",
        ".accessibilityValue(\"", ".accessibilityHint(\"", "prompt = \"", "message = \"",
    ]

    /// The literal text of a Swift string literal starting after its opening quote, without interpolations and
    /// escapes, so `"+\(count)"` and `"\u{2212}"` count as symbols.
    static func literalText(_ source: Substring) -> String {
        var text = ""
        var index = source.startIndex
        while index < source.endIndex {
            let character = source[index]
            if character == "\"" { break }
            if character == "\\" {
                let next = source.index(after: index)
                guard next < source.endIndex else { break }
                if source[next] == "(" {
                    var depth = 0
                    var cursor = next
                    while cursor < source.endIndex {
                        if source[cursor] == "(" { depth += 1 }
                        if source[cursor] == ")" { depth -= 1; if depth == 0 { break } }
                        cursor = source.index(after: cursor)
                    }
                    index = cursor < source.endIndex ? source.index(after: cursor) : cursor
                    continue
                }
                if source[next] == "u", let close = source[next...].firstIndex(of: "}") {
                    index = source.index(after: close)
                    continue
                }
                index = source.index(after: next)
                continue
            }
            text.append(character)
            index = source.index(after: index)
        }
        return text
    }

    /// Literals of user-text calls that contain a letter, as "file: literal".
    static func userTextLiterals(in text: String, file: String) -> [String] {
        var hits: [String] = []
        for call in userTextCalls {
            var searchStart = text.startIndex
            while let range = text.range(of: call, range: searchStart..<text.endIndex) {
                let literal = literalText(text[range.upperBound...])
                if literal.contains(where: \.isLetter) {
                    hits.append("\(file): \(literal)")
                }
                searchStart = range.upperBound
            }
        }
        return hits
    }

    private static func swiftSources(_ folder: String) throws -> [(name: String, text: String)] {
        let url = root.appendingPathComponent(folder)
        let files = try #require(FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil))
        var result: [(String, String)] = []
        for case let file as URL in files where file.pathExtension == "swift" {
            result.append((file.lastPathComponent, try String(contentsOf: file, encoding: .utf8)))
        }
        return result
    }

    @Test func literalTextDropsInterpolationsAndEscapes() {
        #expect(Self.literalText(#"+\(totals.added)").foregroundStyle"#) == "+")
        #expect(Self.literalText(#"\u{2212}\(file.map { "\($0)" })")"#) == "")
        #expect(Self.literalText(#"Stop \(name)")"#) == "Stop ")
        #expect(Self.userTextLiterals(in: #"Text("+\(n)") Button("Save") .help("\u{2318}1")"#, file: "A") == ["A: Save"])
        #expect(Self.userTextLiterals(in: #"alert.messageText = "Quit?""#, file: "B") == ["B: Quit?"])
    }

    @Test func appSourcesShowNoLiteralUserText() throws {
        var hits: [String] = []
        for source in try Self.swiftSources("Sources/StellwerkApp") {
            hits += Self.userTextLiterals(in: source.text, file: source.name)
        }
        #expect(hits == [])
    }

    @Test func coreNeverLocalizes() throws {
        let hits = try Self.swiftSources("Sources/StellwerkCore")
            .filter { $0.text.contains("NSLocalizedString") || $0.text.contains("String(localized:") }
            .map(\.name)
        #expect(hits == [])
    }

    @Test func infoPlistStringsLocalizeTheExportedTypeDescription() throws {
        let info = try #require(
            try PropertyListSerialization.propertyList(
                from: Data(contentsOf: Self.root.appendingPathComponent("Support/Info.plist")), format: nil
            ) as? [String: Any]
        )
        let types = try #require(info["UTExportedTypeDeclarations"] as? [[String: Any]])
        let description = try #require(types.first?["UTTypeDescription"] as? String)
        #expect(description == "Stellwerk session")
        let english = try #require(try Self.plist("en", "InfoPlist.strings") as? [String: String])
        let german = try #require(try Self.plist("de", "InfoPlist.strings") as? [String: String])
        #expect(english == [description: "Stellwerk session"])
        #expect(german == [description: "Stellwerk-Sitzung"])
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
