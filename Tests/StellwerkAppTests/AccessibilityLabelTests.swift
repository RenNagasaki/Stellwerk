import Foundation
@testable import Stellwerk
import StellwerkCore
import Testing

/// Exact English texts VoiceOver reads; the strings come from `Support/en.lproj` through `L10n.bundle`.
@Suite("Accessibility labels")
struct AccessibilityLabelTests {
    static let english = Bundle(
        url: URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Support/en.lproj", isDirectory: true)
    )!
    private static let locale = Locale(identifier: "en_US")
    private static let berlin = TimeZone(identifier: "Europe/Berlin")!
    /// 2026-03-14 14:05 CET.
    private static let fixed = Date(timeIntervalSince1970: 1_773_493_500)

    private static func summary(_ status: SessionStatus, pausePending: Bool = false) -> SessionSummary {
        SessionSummary(
            token: "t", name: "api", projectPath: "/tmp/api", status: status, isLive: true,
            statusSince: fixed, pausePending: pausePending
        )
    }

    private func english<Result>(_ body: () throws -> Result) rethrows -> Result {
        try L10n.$bundle.withValue(Self.english, operation: body)
    }

    @Test func sessionRowNamesStatusProjectAndSpokenTokens() {
        english {
            #expect(AccessibilityText.sessionRow(
                Self.summary(.running), projectLabel: "shop", tokens: 1234, hasConflict: false, locale: Self.locale
            ) == "api, Running, shop, 1.2k tokens")
            #expect(AccessibilityText.sessionRow(
                Self.summary(.waiting(.question)), projectLabel: "shop", tokens: nil, hasConflict: false, locale: Self.locale
            ) == "api, Waiting, shop")
        }
    }

    @Test func sessionRowSaysPausingWhileAPauseIsPendingAndNamesTheConflict() {
        english {
            #expect(AccessibilityText.sessionRow(
                Self.summary(.running, pausePending: true), projectLabel: "shop", tokens: 1, hasConflict: true,
                locale: Self.locale
            ) == "api, Pausing, shop, 1 token, Writes in the same working directory as another session")
        }
    }

    @Test func terminalHostLabelAndStatusValue() {
        english {
            #expect(AccessibilityText.terminal(name: "api") == "api, terminal")
            let status = StatusPresentation(
                summary: Self.summary(.limit(resetsAt: nil)), now: Self.fixed, timeZone: Self.berlin, locale: Self.locale
            )
            #expect(status.label == "Limit")
        }
    }

    @Test func limitMeterSpeaksPercentAndReset() {
        english {
            let limits = LimitWindows(
                fiveHour: RateLimitWindow(usedPercentage: 42, resetsAt: Self.fixed),
                sevenDay: RateLimitWindow(usedPercentage: 100, resetsAt: Self.fixed.addingTimeInterval(24 * 3600)),
                now: Self.fixed.addingTimeInterval(-3600),
                locale: Self.locale,
                timeZone: Self.berlin
            )
            #expect(limits.windows.map(\.label) == ["5 hours", "Week"])
            #expect(limits.windows.map(\.accessibilityValue) == [
                "42% used, resets 2:05\u{202F}PM",
                "100% used, resets Sun 2:05\u{202F}PM",
            ])
        }
    }

    @Test func changesSpeakLineCountsWithPlurals() {
        english {
            #expect(AccessibilityText.changes(added: 1, deleted: 17) == "1 line added, 17 lines deleted")
            #expect(AccessibilityText.changes(added: 0, deleted: 1) == "0 lines added, 1 line deleted")
        }
    }

    @Test func sectionValueCountsSessionsAndStatuses() {
        english {
            let counts = StatusCounts([.running, .waiting(.question), .running])
            #expect(AccessibilityText.section(sessions: 3, counts: counts) == "3 sessions, 1 waiting, 2 running")
            #expect(AccessibilityText.section(sessions: 0, counts: StatusCounts()) == "0 sessions")
        }
    }
}
