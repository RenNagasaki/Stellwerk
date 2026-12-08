import Foundation
@testable import Stellwerk
import StellwerkCore
import Testing

/// Exact ICU output for both app languages; U+202F (narrow no-break space) and U+00A0 (no-break space) are
/// spelled out because ICU puts them there.
@Suite("Localization formats")
struct LocalizationFormatTests {
    private static let english = Locale(identifier: "en_US")
    private static let german = Locale(identifier: "de_DE")
    private static let berlin = TimeZone(identifier: "Europe/Berlin")!

    /// 2026-03-14 14:05 CET, a Saturday.
    private static let fixed = Date(timeIntervalSince1970: 1_773_493_500)
    private static let sameDayMorning = fixed.addingTimeInterval(-4 * 3600)
    private static let dayBefore = fixed.addingTimeInterval(-24 * 3600)

    private static let record = SessionRecord(
        resumeSessionID: "id",
        folder: "/tmp/project",
        workingRoot: "/tmp/project",
        isIndependent: false,
        groupID: nil,
        userName: nil,
        name: "Session",
        lastActivity: nil,
        outcome: .done,
        startedAt: fixed.addingTimeInterval(-600),
        endedAt: fixed
    )

    @Test func sameDayResetTimeFollowsTheLocaleClock() {
        #expect(MetricsFormat.resetTime(Self.fixed, now: Self.sameDayMorning, locale: Self.english, timeZone: Self.berlin)
            == "2:05\u{202F}PM")
        #expect(MetricsFormat.resetTime(Self.fixed, now: Self.sameDayMorning, locale: Self.german, timeZone: Self.berlin)
            == "14:05")
    }

    @Test func laterDayResetTimeAddsTheWeekday() {
        #expect(MetricsFormat.resetTime(Self.fixed, now: Self.dayBefore, locale: Self.english, timeZone: Self.berlin)
            == "Sat 2:05\u{202F}PM")
        #expect(MetricsFormat.resetTime(Self.fixed, now: Self.dayBefore, locale: Self.german, timeZone: Self.berlin)
            == "Sa. 14:05")
    }

    /// 17:05 in Berlin is already Sunday 01:05 in Tokyo.
    @Test func resetTimeUsesTheGivenTimeZoneForTheDay() {
        let tokyo = TimeZone(identifier: "Asia/Tokyo")!
        let now = Self.fixed.addingTimeInterval(3 * 3600)
        #expect(MetricsFormat.resetTime(Self.fixed, now: now, locale: Self.german, timeZone: Self.berlin) == "14:05")
        #expect(MetricsFormat.resetTime(Self.fixed, now: now, locale: Self.german, timeZone: tokyo) == "Sa. 22:05")
    }

    @Test func historyDayHeaderAndTime() {
        let older = HistorySection(kind: .date(Self.fixed), records: [Self.record])
        #expect(HistoryPresentation.title(of: older, isFirstOfWeek: false, timeZone: Self.berlin, locale: Self.english)
            == "Sat, Mar 14, 2026")
        #expect(HistoryPresentation.title(of: older, isFirstOfWeek: false, timeZone: Self.berlin, locale: Self.german)
            == "Sa. 14. M\u{00E4}rz 2026")
        #expect(HistoryPresentation.endTime(Self.record, in: older, timeZone: Self.berlin, locale: Self.english)
            == "2:05\u{202F}PM")
        #expect(HistoryPresentation.endTime(Self.record, in: older, timeZone: Self.berlin, locale: Self.german)
            == "14:05")
    }

    @Test func historyTimeInTheWeekNamesTheDay() {
        let week = HistorySection(kind: .thisWeek(Self.fixed), records: [Self.record])
        #expect(HistoryPresentation.endTime(Self.record, in: week, timeZone: Self.berlin, locale: Self.english)
            == "Sat 2:05\u{202F}PM")
        #expect(HistoryPresentation.endTime(Self.record, in: week, timeZone: Self.berlin, locale: Self.german)
            == "Sa. 14:05")
    }

    @Test(arguments: [
        (1_234, "1.2k", "1,2k"),
        (1_250_000, "1.3M", "1,3M"),
        (950, "950", "950"),
        (1_250, "1.3k", "1,3k"),
        (9_960, "10k", "10k"),
        (184_000, "184k", "184k"),
        (999_999, "1M", "1M"),
        (12_600_000, "13M", "13M"),
        (0, "0", "0"),
    ])
    func tokenCountsAreCompactWithTheLocaleSeparator(count: Int, english: String, german: String) {
        #expect(MetricsFormat.tokens(count, locale: Self.english) == english)
        #expect(MetricsFormat.tokens(count, locale: Self.german) == german)
    }

    @Test func costIsUSDInTheLocaleFormat() {
        #expect(MetricsFormat.cost(2.4, locale: Self.english) == "\u{2248} $2.40")
        #expect(MetricsFormat.cost(2.4, locale: Self.german) == "\u{2248} 2,40\u{00A0}$")
    }

    @Test(arguments: [(2.405, "\u{2248} $2.41"), (2.404, "\u{2248} $2.40"), (0.005, "\u{2248} $0.01"), (0.0, "\u{2248} $0.00")])
    func costRoundsHalfAwayFromZero(usd: Double, expected: String) {
        #expect(MetricsFormat.cost(usd, locale: Self.english) == expected)
    }

    @Test func percentFollowsTheLocale() {
        #expect(MetricsFormat.percent(57.4, locale: Self.english) == "57%")
        #expect(MetricsFormat.percent(57.4, locale: Self.german) == "57\u{00A0}%")
    }

    @Test func limitWindowsUseTheInjectedLocaleAndZone() throws {
        let json = """
            {"session_id": "s", "rate_limits": {
            "five_hour": {"used_percentage": 42, "resets_at": 1773493500},
            "seven_day": {"used_percentage": 100, "resets_at": 1773579900}}}
            """
        let snapshot = try StatusLineSnapshot.decode(Data(json.utf8))
        let windows = LimitWindows(snapshot: snapshot, now: Self.sameDayMorning, locale: Self.german, timeZone: Self.berlin)
        #expect(windows.windows.map(\.id) == ["fiveHour", "sevenDay"])
        #expect(windows.windows.map(\.percentText) == ["42\u{00A0}%", "100\u{00A0}%"])
        #expect(windows.windows.map(\.resetText) == ["14:05", "So. 14:05"])
    }
}
