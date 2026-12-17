import AppKit
@testable import Stellwerk
import StellwerkCore
import Testing

/// WCAG 2.x contrast of the Theme colours, measured from their hex values. Text needs 4.5:1; status dots and
/// markers, focus rings, the meter fill, input field borders and group colours (as `Theme.groupDisplay` shows
/// them) need 3:1. Not measured (decorative): card and panel borders, separators, hover and drop highlights,
/// selected-row and selected-segment fills (selection is also a trait), the waiting halo; disabled controls.
///
/// Tinted terminals: at `TerminalTint.safeStrength` (stronger is the user's choice, Settings warns), with
/// Claude Code's colours by role (docs/m0-spike.md); dim text held to 3:1, its background blocks not measured.
@Suite("Contrast")
struct ContrastTests {
    struct Pair: CustomTestStringConvertible, Sendable {
        let name: String
        let foreground: UInt32
        let opacity: Double
        let background: UInt32
        let minimum: Double

        var testDescription: String { name }
    }

    static func ratio(_ pair: Pair) -> Double {
        Contrast.ratio(foreground: pair.foreground, opacity: pair.opacity, background: pair.background)
    }

    private typealias H = Theme.Hex
    private static let text = 4.5
    private static let nonText = 3.0

    private static func pairs(_ kind: String, _ foreground: [(String, UInt32)], on backgrounds: [(String, UInt32)],
                              minimum: Double, opacity: Double = 1) -> [Pair] {
        foreground.flatMap { fg in
            backgrounds.map { bg in
                Pair(name: "\(kind): \(fg.0) on \(bg.0)", foreground: fg.1, opacity: opacity, background: bg.1, minimum: minimum)
            }
        }
    }

    private static let surfaces: [(String, UInt32)] = [
        ("background", H.background), ("sidebar", H.sidebar), ("surface", H.surface),
        ("selectedRow", H.selectedRow), ("hover", H.hover),
    ]
    private static let statusColours: [(String, UInt32)] = [
        ("accent", H.accent), ("waiting", H.waiting), ("done", H.done), ("ended", H.ended), ("error", H.error),
        ("secondaryText", H.secondaryText),
    ]

    static let measured: [Pair] =
        pairs("text", [("text", H.text), ("secondaryText", H.secondaryText), ("labelText", H.labelText)]
            + statusColours.filter { $0.0 != "secondaryText" }, on: surfaces, minimum: text)
        + pairs("text", [("text", H.text)], on: [("warningBackground", H.warningBackground)], minimum: text)
        + pairs("text", [("text", H.text), ("labelText", H.labelText)],
                on: [("infoBackground", H.infoBackground)], minimum: text)
        + [
            Pair(name: "text: background on accent (primary button)", foreground: H.background, opacity: 1,
                 background: H.accent, minimum: text),
            Pair(name: "text: background on waiting (rail waiting count)", foreground: H.background, opacity: 1,
                 background: H.waiting, minimum: text),
        ]
        + pairs("status dot", statusColours, on: surfaces, minimum: nonText)
        + pairs("notice icon", [("waiting", H.waiting)], on: [("warningBackground", H.warningBackground)], minimum: nonText)
        + pairs("limit meter fill", [("accent", H.accent), ("waiting", H.waiting)],
                on: [("background", H.background)], minimum: nonText)
        + pairs("waiting pulse frame (tab bar)", [("waiting", H.waiting)], on: [("sidebar", H.sidebar)], minimum: nonText)
        + pairs("radio ring", [("secondaryText", H.secondaryText)], on: [("surface", H.surface)], minimum: nonText)
        + pairs("radio ring", [("accent", H.accent)], on: [("selectedRow", H.selectedRow)], minimum: nonText)
        + pairs("focus ring", [("accent", H.accent)], on: [("sidebar", H.sidebar), ("selectedRow", H.selectedRow)],
                minimum: nonText, opacity: Theme.focusRingOpacity)

    /// Palette entries and custom colours at the corners of the RGB cube.
    static let groupColours: [(String, GroupColor)] = PaletteColor.allCases.map { ($0.rawValue, .palette($0)) } + [
        ("white", .custom(rgb: 0xFFFFFF)), ("black", .custom(rgb: 0x000000)), ("red", .custom(rgb: 0xFF0000)),
        ("green", .custom(rgb: 0x00FF00)), ("blue", .custom(rgb: 0x0000FF)), ("cyan", .custom(rgb: 0x00FFFF)),
        ("magenta", .custom(rgb: 0xFF00FF)), ("yellow", .custom(rgb: 0xFFFF00)),
    ]

    private static let tintedTerminals: [(String, UInt32)] = groupColours.map { name, colour in
        let background = TerminalTint.background(
            base: H.background, tint: Theme.groupDisplay(colour), strength: TerminalTint.safeStrength
        )
        return ("terminal tinted \(name)", background)
    }

    /// Colours Claude Code draws, by role (docs/m0-spike.md > Terminal tint probe).
    static let claudeCodeColours: [Pair] = [
        0x999999, 0xD77757, 0xEB9F7F, 0xE49070, 0xDF8666, 0xDC8161, 0xDA7C5C, 0xE69575, 0xE99A7A, 0xB1B9F9, 0x4EBA65,
        0xFFFFFF, 0x9E9E9E, 0xA3A3A3, 0xA8A8A8, 0xB2B2B2, 0xB7B7B7, 0xBCBCBC, 0xC1C1C1, H.text,
    ].map { Pair(name: "Claude Code text \(String($0, radix: 16))", foreground: $0, opacity: 1, background: H.background,
                 minimum: text) }
        + [Pair(name: "Claude Code dim text", foreground: H.text, opacity: 0.5, background: H.background, minimum: nonText)]
        + [0x888888, 0xFFC107].map {
            Pair(name: "Claude Code border \(String($0, radix: 16))", foreground: $0, opacity: 1,
                 background: H.background, minimum: nonText)
        }

    /// Claude Code colours below their threshold already on the plain background; the tint cannot be held to them.
    static let claudeCodeNotMeasured = claudeCodeColours.filter { ratio($0) < $0.minimum }

    static let tinted: [Pair] =
        pairs("tinted terminal text", [("text", H.text), ("secondaryText", H.secondaryText)], on: tintedTerminals,
              minimum: text)
        + pairs("selected tab status dot", statusColours, on: tintedTerminals, minimum: nonText)
        + pairs("selected tab underline", [("accent", H.accent)], on: tintedTerminals, minimum: nonText)
        + pairs("waiting pulse frame (pane)", [("waiting", H.waiting)],
                on: tintedTerminals + [("terminal plain", H.background)], minimum: nonText)
        + claudeCodeColours.filter { ratio($0) >= $0.minimum }.flatMap { colour in
            tintedTerminals.map { name, background in
                Pair(name: "\(colour.name) on \(name)", foreground: colour.foreground, opacity: colour.opacity,
                     background: background, minimum: colour.minimum)
            }
        }

    static let groupDisplayColours: [Pair] = pairs(
        "group colour", groupColours.map { ($0.0, Theme.groupDisplay($0.1)) }, on: surfaces, minimum: nonText
    )

    /// The search field's border has its own colour: the shared border would need more lightness than a contrast
    /// fix may move a colour.
    static let inputFieldBorders = pairs(
        "input field border", [("inputBorder", H.inputBorder)], on: [("sidebar", H.sidebar), ("background", H.background)],
        minimum: nonText
    )

    @Test(arguments: measured)
    func pairMeetsItsThreshold(_ pair: Pair) {
        #expect(Self.ratio(pair) >= pair.minimum, "\(pair.name): \(Self.ratio(pair))")
    }

    @Test(arguments: tinted)
    func tintedTerminalPairMeetsItsThreshold(_ pair: Pair) {
        #expect(Self.ratio(pair) >= pair.minimum, "\(pair.name): \(Self.ratio(pair))")
    }

    @Test func everyClaudeCodeColourReachesItsThresholdOnThePlainBackground() {
        #expect(Self.claudeCodeNotMeasured.map { "\($0.name): \(Self.ratio($0))" } == [])
    }

    @Test(arguments: groupDisplayColours)
    func groupColourMeetsThreeToOne(_ pair: Pair) {
        #expect(Self.ratio(pair) >= pair.minimum, "\(pair.name): \(Self.ratio(pair))")
    }

    @Test(arguments: PaletteColor.allCases)
    func paletteColoursAreShownUnchanged(_ entry: PaletteColor) {
        #expect(Theme.groupDisplay(.palette(entry)) == entry.rgb)
    }

    @Test func aCustomColourTooDarkIsLightened() {
        #expect(Theme.groupDisplay(.custom(rgb: 0x000000)) == 0x757575)
        #expect(Theme.groupDisplay(.custom(rgb: 0x0000FF)) == 0x6161FF)
    }

    @Test(arguments: inputFieldBorders)
    func inputFieldBorderMeetsThreeToOne(_ pair: Pair) {
        #expect(Self.ratio(pair) >= pair.minimum, "\(pair.name): \(Self.ratio(pair))")
    }
}
