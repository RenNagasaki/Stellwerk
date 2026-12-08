import AppKit
@testable import Stellwerk
import Testing

/// WCAG 2.x contrast of the Theme colours, measured from their hex values. Text needs 4.5:1; status dots and
/// markers, focus rings, the meter fill and input field borders need 3:1. Not measured (decorative): card and
/// panel borders, separators, hover and drop highlights, selected-row and selected-segment fills (selection is
/// also a trait), group colour dots (the group name stands next to them), the waiting halo; disabled controls.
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

    static func components(_ hex: UInt32) -> [Double] {
        let color = NSColor(hex: hex)
        return [color.redComponent, color.greenComponent, color.blueComponent].map(Double.init)
    }

    static func luminance(_ rgb: [Double]) -> Double {
        let linear = rgb.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
    }

    /// Composites the foreground over its background per sRGB channel before linearization.
    static func ratio(_ pair: Pair) -> Double {
        let top = components(pair.foreground)
        let bottom = components(pair.background)
        let blended = zip(top, bottom).map { pair.opacity * $0 + (1 - pair.opacity) * $1 }
        let a = luminance(blended)
        let b = luminance(bottom)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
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
        ("accent", H.accent), ("waiting", H.waiting), ("done", H.done), ("error", H.error),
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
        + pairs("radio ring", [("secondaryText", H.secondaryText)], on: [("surface", H.surface)], minimum: nonText)
        + pairs("radio ring", [("accent", H.accent)], on: [("selectedRow", H.selectedRow)], minimum: nonText)
        + pairs("focus ring", [("accent", H.accent)], on: [("sidebar", H.sidebar), ("selectedRow", H.selectedRow)],
                minimum: nonText, opacity: Theme.focusRingOpacity)

    /// The search field's border has its own colour: the shared border would need more lightness than a contrast
    /// fix may move a colour.
    static let inputFieldBorders = pairs(
        "input field border", [("inputBorder", H.inputBorder)], on: [("sidebar", H.sidebar), ("background", H.background)],
        minimum: nonText
    )

    @Test func blackOnWhiteIs21() {
        let pair = Pair(name: "black on white", foreground: 0x000000, opacity: 1, background: 0xFFFFFF, minimum: 21)
        #expect(Self.ratio(pair) == 21.0)
    }

    @Test func halfOpaqueWhiteOverBlackIsCompositedBeforeLinearization() {
        let pair = Pair(name: "white 50% on black", foreground: 0xFFFFFF, opacity: 0.5, background: 0x000000, minimum: 0)
        #expect(abs(Self.ratio(pair) - 5.28) < 0.01)
    }

    @Test(arguments: measured)
    func pairMeetsItsThreshold(_ pair: Pair) {
        #expect(Self.ratio(pair) >= pair.minimum, "\(pair.name): \(Self.ratio(pair))")
    }

    @Test(arguments: inputFieldBorders)
    func inputFieldBorderMeetsThreeToOne(_ pair: Pair) {
        #expect(Self.ratio(pair) >= pair.minimum, "\(pair.name): \(Self.ratio(pair))")
    }
}
