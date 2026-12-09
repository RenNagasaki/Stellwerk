import Foundation
import Testing
@testable import StellwerkCore

@Suite struct GroupColorRawValueTests {
    @Test func paletteAndCustomRoundTrip() {
        for entry in PaletteColor.allCases {
            #expect(GroupColor.palette(entry).rawValue == entry.rawValue)
            #expect(GroupColor(rawValue: entry.rawValue) == .palette(entry))
        }
        #expect(GroupColor.custom(rgb: 0x12AB34).rawValue == "#12AB34")
        #expect(GroupColor(rawValue: "#12AB34") == .custom(rgb: 0x12AB34))
        #expect(GroupColor.custom(rgb: 0x00000A).rawValue == "#00000A")
    }

    @Test func lowercaseHexIsAccepted() {
        #expect(GroupColor(rawValue: "#12ab34") == .custom(rgb: 0x12AB34))
    }

    @Test func aPaletteValueNormalizesToThePaletteEntry() {
        #expect(GroupColor(rawValue: "#7db3ff") == .palette(.blue))
        #expect(GroupColor(rgb: 0xFF9AA3B2) == .palette(.grey))
        #expect(GroupColor(rgb: 0x1_12AB34) == .custom(rgb: 0x12AB34))
    }

    @Test(arguments: ["teal", "#12", "#12AB3G", "12AB34", "#12AB345", "#+2AB34", "", "#"])
    func invalidRawValuesAreRejected(raw: String) {
        #expect(GroupColor(rawValue: raw) == nil)
    }
}

@Suite struct ContrastMathTests {
    @Test func blackOnWhiteIs21() {
        #expect(abs(Contrast.ratio(foreground: 0x000000, background: 0xFFFFFF) - 21) < 1e-9)
        #expect(abs(Contrast.ratio(foreground: 0xFFFFFF, opacity: 1, background: 0x000000) - 21) < 1e-9)
    }

    @Test func halfWhiteOverBlackCompositesBeforeLinearization() {
        #expect(abs(Contrast.ratio(foreground: 0xFFFFFF, opacity: 0.5, background: 0x000000) - 5.28) < 0.01)
    }

    @Test func luminanceUsesTheWCAGThreshold() {
        #expect(abs(Contrast.luminance(0xFFFFFF) - 1) < 1e-12)
        #expect(Contrast.luminance(0x000000) == 0)
        #expect(Contrast.components(0x0A0000) == [10.0 / 255, 0, 0])
        #expect(abs(Contrast.luminance(0x0A0000) - 0.2126 * (10.0 / 255) / 12.92) < 1e-12)
    }

    @Test func mixRoundsToTheNearestChannelValue() {
        #expect(Contrast.mix(0x000000, 0xFFFFFF, amount: 0.5) == 0x808080)
        #expect(Contrast.mix(0x0F1115, 0x7DB3FF, amount: 0.06) == 0x161B23)
        #expect(Contrast.mix(0x0F1115, 0xFFFFFF, amount: 0.15) == 0x333538)
    }

    @Test func mixTowardsADarkerTintAndClampsTheAmount() {
        #expect(Contrast.mix(0xFFFFFF, 0x000000, amount: 0.5) == 0x808080)
        #expect(Contrast.mix(0x102030, 0x000000, amount: 2) == 0x000000)
        #expect(Contrast.mix(0x102030, 0xFFFFFF, amount: -1) == 0x102030)
    }

    @Test func lightenedKeepsAColourThatAlreadyReachesTheMinimum() {
        #expect(Contrast.lightened(0x7DB3FF, toReach: 3.0, against: [0x0F1115]) == 0x7DB3FF)
    }

    @Test func lightenedRaisesLightnessAndKeepsTheHue() {
        let backgrounds: [UInt32] = [0x0F1115, 0x1A1D23]
        #expect(Contrast.ratio(foreground: 0x200000, background: 0x0F1115) < 3.0)
        let result = Contrast.lightened(0x200000, toReach: 3.0, against: backgrounds)
        for background in backgrounds {
            #expect(Contrast.ratio(foreground: result, background: background) >= 3.0)
        }
        #expect(result >> 16 > 0x20)
        #expect(result & 0xFFFF == 0)
        #expect(Contrast.hsl(result).0 == 0)
        let darker = Contrast.lightened(0x200000, toReach: 3.0, against: [0x000000])
        #expect(Contrast.ratio(foreground: darker, background: 0x000000) >= 3.0)
    }

    @Test func lightenedGivesWhiteWhenNothingElseReaches() {
        #expect(Contrast.lightened(0x200000, toReach: 21, against: [0x000000]) == 0xFFFFFF)
    }
}

@Suite struct TerminalTintTests {
    @Test func noTintOrZeroStrengthKeepsTheBase() {
        #expect(TerminalTint.background(base: 0x0F1115, tint: nil, strength: TerminalTint.defaultStrength) == 0x0F1115)
        #expect(TerminalTint.background(base: 0x0F1115, tint: 0x7DB3FF, strength: 0) == 0x0F1115)
        #expect(TerminalTint.background(base: 0x0F1115, tint: 0x7DB3FF, strength: -0.2) == 0x0F1115)
    }

    @Test func strengthIsClamped() {
        #expect(TerminalTint.clamp(0.9) == TerminalTint.maxStrength)
        #expect(TerminalTint.maxStrength == 0.5)
        #expect(TerminalTint.clamp(.nan) == TerminalTint.defaultStrength)
        #expect(TerminalTint.clamp(-1) == 0)
        #expect(TerminalTint.background(base: 0x0F1115, tint: 0xFFFFFF, strength: 0.9)
            == Contrast.mix(0x0F1115, 0xFFFFFF, amount: TerminalTint.maxStrength))
        #expect(TerminalTint.background(base: 0x0F1115, tint: 0x7DB3FF, strength: .nan)
            == Contrast.mix(0x0F1115, 0x7DB3FF, amount: TerminalTint.defaultStrength))
    }

    @Test func onlyStrengthsAboveTheSafeOneInWholePercentExceedIt() {
        #expect(!TerminalTint.exceedsSafeStrength(0.06))
        #expect(!TerminalTint.exceedsSafeStrength(0.11))
        #expect(!TerminalTint.exceedsSafeStrength(0.11 + 1e-9))
        #expect(TerminalTint.exceedsSafeStrength(0.12))
        #expect(TerminalTint.exceedsSafeStrength(0.5))
        #expect(!TerminalTint.exceedsSafeStrength(.nan))
    }

    @Test func defaultStrengthTintsTheBase() {
        #expect(TerminalTint.background(base: 0x0F1115, tint: 0x7DB3FF, strength: TerminalTint.defaultStrength)
            == 0x161B23)
    }
}
