import Foundation
@testable import Stellwerk
import StellwerkCore
import Testing

@Suite("Status presentation of ended and done sessions")
struct StatusPresentationTests {
    private static let support = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Support", isDirectory: true)
    private static let english = Bundle(url: support.appendingPathComponent("en.lproj", isDirectory: true))!
    private static let german = Bundle(url: support.appendingPathComponent("de.lproj", isDirectory: true))!
    private static let locale = Locale(identifier: "en_US")
    private static let berlin = TimeZone(identifier: "Europe/Berlin")!
    private static let fixed = Date(timeIntervalSince1970: 1_773_493_500)

    private static func summary(_ status: SessionStatus, isLive: Bool) -> SessionSummary {
        SessionSummary(token: "t", name: "api", projectPath: "/tmp/api", status: status, isLive: isLive, statusSince: fixed)
    }

    private static func presentation(_ status: SessionStatus, isLive: Bool) -> StatusPresentation {
        StatusPresentation(summary: summary(status, isLive: isLive), now: fixed, timeZone: berlin, locale: locale)
    }

    private struct Texts: Equatable {
        let label: String
        let short: String
        let count: String
        let row: String
    }

    private static func texts(_ status: SessionStatus, isLive: Bool, in bundle: Bundle) -> Texts {
        L10n.$bundle.withValue(bundle) {
            let summary = summary(status, isLive: isLive)
            return Texts(
                label: presentation(status, isLive: isLive).label,
                short: StatusPresentation.shortLabel(summary),
                count: StatusPresentation.count(2, of: StatusCategory(status)),
                row: AccessibilityText.sessionRow(
                    summary, projectLabel: "shop", tokens: nil, hasConflict: false, locale: locale
                )
            )
        }
    }

    @Test func anEndedSessionReadsEndedAndAnIdleLiveOneReadsDone() {
        #expect(Self.texts(.ended, isLive: false, in: Self.english)
            == Texts(label: "Ended", short: "Ended", count: "2 ended", row: "api, Ended, shop"))
        #expect(Self.texts(.done, isLive: true, in: Self.english)
            == Texts(label: "Done", short: "Done", count: "2 done", row: "api, Done, shop"))
        #expect(Self.texts(.ended, isLive: false, in: Self.german)
            == Texts(label: "beendet", short: "beendet", count: "2 beendet", row: "api, beendet, shop"))
        #expect(Self.texts(.done, isLive: true, in: Self.german)
            == Texts(label: "fertig", short: "fertig", count: "2 fertig", row: "api, fertig, shop"))
    }

    @Test func endedHasItsOwnDotAndColour() {
        let ended = Self.presentation(.ended, isLive: false)
        let done = Self.presentation(.done, isLive: true)
        let paused = Self.presentation(.paused, isLive: false)
        #expect(ended.dot == .ringDot)
        #expect(ended.color == Theme.ended)
        #expect(ended.dot != done.dot && ended.dot != paused.dot)
        #expect(ended.color != done.color && ended.color != paused.color)
        #expect(Theme.Hex.ended != Theme.Hex.done && Theme.Hex.ended != Theme.Hex.secondaryText)
    }
}
