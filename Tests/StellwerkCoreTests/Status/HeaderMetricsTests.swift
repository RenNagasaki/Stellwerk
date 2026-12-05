import Foundation
import Testing
@testable import StellwerkCore

private let berlin = TimeZone(identifier: "Europe/Berlin")!
private let german = Locale(identifier: "de_DE")
private let english = Locale(identifier: "en_US")

private func at(_ epochSeconds: TimeInterval) -> Date {
    Date(timeIntervalSince1970: epochSeconds)
}

// 2026-12-05 10:00 CET, a Saturday.
private let saturdayMorning = at(1_796_461_200)

@Suite struct HeaderMetricsTests {
    @Test(arguments: [
        (950, "950"),
        (999, "999"),
        (1_000, "1k"),
        (1_250, "1.3k"),
        (9_960, "10k"),
        (184_000, "184k"),
        (999_999, "1M"),
        (1_234_567, "1.2M"),
        (12_600_000, "13M"),
        (0, "0"),
    ])
    func tokensAreCompact(count: Int, expected: String) {
        #expect(HeaderMetrics.tokens(count) == expected)
    }

    @Test(arguments: [
        (2.406, "\u{2248} $2.41"),
        (2.404, "\u{2248} $2.40"),
        (2.405, "\u{2248} $2.41"),
        (0.0, "\u{2248} $0.00"),
        (0.005, "\u{2248} $0.01"),
        (123.4, "\u{2248} $123.40"),
    ])
    func costIsRoundedHalfAwayFromZero(usd: Double, expected: String) {
        #expect(HeaderMetrics.cost(usd) == expected)
    }

    @Test func percentFollowsTheLocale() {
        #expect(HeaderMetrics.percent(57.4, locale: german) == "57\u{00A0}%")
        #expect(HeaderMetrics.percent(57.4, locale: english) == "57%")
    }

    @Test func resetLaterTodayShowsOnlyTheTime() {
        let reset = at(1_796_477_400)
        #expect(HeaderMetrics.resetTime(reset, now: saturdayMorning, locale: german, timeZone: berlin) == "14:30")
        #expect(HeaderMetrics.resetTime(reset, now: saturdayMorning, locale: english, timeZone: berlin) == "14:30")
    }

    @Test func resetOnAnotherDayShowsTheWeekday() {
        let reset = at(1_796_630_400)
        #expect(HeaderMetrics.resetTime(reset, now: saturdayMorning, locale: german, timeZone: berlin) == "Mo. 09:00")
        #expect(HeaderMetrics.resetTime(reset, now: saturdayMorning, locale: english, timeZone: berlin) == "Mon 09:00")
    }

    @Test func dayBoundaryIsLocalNotUTC() {
        let now = at(1_796_509_800)
        let reset = at(1_796_513_400)
        #expect(HeaderMetrics.resetTime(reset, now: now, locale: german, timeZone: berlin) == "So. 00:30")
        #expect(HeaderMetrics.resetTime(reset, now: now, locale: english, timeZone: berlin) == "Sun 00:30")
    }

    @Test func dstChangeDaySameDay() {
        let now = at(1_792_881_000)
        let reset = at(1_792_899_000)
        #expect(HeaderMetrics.resetTime(reset, now: now, locale: german, timeZone: berlin) == "04:30")
        #expect(HeaderMetrics.resetTime(reset, now: now, locale: english, timeZone: berlin) == "04:30")
    }

    @Test func dstChangeDayFromTheDayBefore() {
        let now = at(1_792_872_000)
        let reset = at(1_792_918_800)
        #expect(HeaderMetrics.resetTime(reset, now: now, locale: german, timeZone: berlin) == "So. 10:00")
        #expect(HeaderMetrics.resetTime(reset, now: now, locale: english, timeZone: berlin) == "Sun 10:00")
    }

    @Test func fullSnapshotInGerman() {
        let snapshot = StatusLineSnapshot(
            sessionID: "a", modelID: nil, modelDisplayName: nil, totalCostUSD: 2.4134,
            totalInputTokens: 180_000, totalOutputTokens: 4_123, contextUsedPercentage: 62,
            fiveHour: RateLimitWindow(usedPercentage: 57.4, resetsAt: at(1_796_477_400)),
            sevenDay: RateLimitWindow(usedPercentage: 64.5, resetsAt: at(1_796_630_400)))
        let metrics = HeaderMetrics(snapshot: snapshot, locale: german, timeZone: berlin, now: saturdayMorning)
        #expect(metrics == HeaderMetrics(
            tokens: "184k", cost: "\u{2248} $2.41",
            fiveHourPercent: "57\u{00A0}%", fiveHourReset: "14:30",
            sevenDayPercent: "64\u{00A0}%", sevenDayReset: "Mo. 09:00"))
    }

    @Test func emptySnapshotHasNoFields() {
        let snapshot = StatusLineSnapshot(
            sessionID: "a", modelID: nil, modelDisplayName: nil, totalCostUSD: nil, totalInputTokens: nil,
            totalOutputTokens: nil, contextUsedPercentage: nil, fiveHour: nil, sevenDay: nil)
        let metrics = HeaderMetrics(snapshot: snapshot, locale: english, timeZone: berlin, now: saturdayMorning)
        #expect(metrics == HeaderMetrics(tokens: nil, cost: nil, fiveHourPercent: nil,
                                         fiveHourReset: nil, sevenDayPercent: nil, sevenDayReset: nil))
    }
}
