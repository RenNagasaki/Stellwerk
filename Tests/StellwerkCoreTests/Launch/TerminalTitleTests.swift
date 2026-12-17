import Testing
@testable import StellwerkCore

// Title strings as recorded in docs/m0-spike.md, "M2 T0".
@Suite struct TerminalTitleTests {
    @Test(arguments: [
        ("✳ Touch marker.txt", "Touch marker.txt"),
        ("◐ Touch marker.txt", "Touch marker.txt"),
        ("◑ Touch marker.txt", "Touch marker.txt"),
        ("Touch marker.txt", "Touch marker.txt"),
        ("✳ ◐  Fix the build ", "Fix the build"),
        ("⠋ Spinner frame", "Spinner frame"),
        ("✳\u{FE0F} Emoji variant", "Emoji variant"),
    ])
    func stripsTheLeadingStatusGlyphs(raw: String, expected: String) {
        #expect(TerminalTitle.parse(raw) == expected)
    }

    @Test(arguments: ["Claude Code", "✳ Claude Code", "◐ Claude Code", "◑ Claude Code", "", "✳ ", "   "])
    func genericOrEmptyTitleIsNil(raw: String) {
        #expect(TerminalTitle.parse(raw) == nil)
    }

    @Test func leadingDigitsAndPunctuationStay() {
        #expect(TerminalTitle.parse("✳ 3 failing tests") == "3 failing tests")
        #expect(TerminalTitle.parse("✳ \"Quoted\" task") == "\"Quoted\" task")
        #expect(TerminalTitle.parse("[WIP] Refactor") == "[WIP] Refactor")
    }

    @Test func titleThatOnlyContainsTheGenericNameIsKept() {
        #expect(TerminalTitle.parse("✳ Claude Code docs") == "Claude Code docs")
    }
}
