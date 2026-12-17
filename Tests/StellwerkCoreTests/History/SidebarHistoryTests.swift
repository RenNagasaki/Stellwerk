import Foundation
import Testing
@testable import StellwerkCore

private let berlin: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
    return calendar
}()

private func berlinDate(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0,
                        _ second: Int = 0) -> Date {
    berlin.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second))!
}

// Wednesday after the end of summer time on Sunday 2026-10-25 (that day has 25 hours).
private let now = berlinDate(2026, 10, 28, 12)

private func ids(_ records: [SessionRecord]) -> [String] {
    records.map(\.id)
}

private func visible(
    _ records: [SessionRecord],
    period: SidebarHistoryPeriod,
    show: Bool = true,
    open: Set<String> = []
) -> [String] {
    ids(SidebarHistory.records(
        records,
        settings: SidebarHistorySettings(show: show, period: period),
        openSessionIDs: open,
        now: now,
        calendar: berlin
    ))
}

@Suite struct SidebarHistoryTests {
    @Test func todayStartsAtMidnightOfNowsDay() {
        let records = [
            HistoryFixtures.record("midnight", endedAt: berlinDate(2026, 10, 28)),
            HistoryFixtures.record("before", endedAt: berlinDate(2026, 10, 27, 23, 59, 59)),
            HistoryFixtures.record("noon", endedAt: berlinDate(2026, 10, 28, 11)),
        ]
        #expect(visible(records, period: .today) == ["noon", "midnight"])
    }

    @Test func sevenDaysAcrossTheEndOfSummerTime() {
        #expect(SidebarHistory.windowStart(of: .sevenDays, now: now, calendar: berlin)
            == Date(timeIntervalSince1970: 1_792_620_000))
        let records = [
            HistoryFixtures.record("start", endedAt: berlinDate(2026, 10, 22)),
            HistoryFixtures.record("before", endedAt: berlinDate(2026, 10, 21, 23, 59, 59)),
            HistoryFixtures.record("halfPast", endedAt: berlinDate(2026, 10, 22, 0, 30)),
            HistoryFixtures.record("dstDay", endedAt: berlinDate(2026, 10, 25, 2, 30)),
        ]
        #expect(visible(records, period: .sevenDays) == ["dstDay", "halfPast", "start"])
    }

    @Test func thirtyDaysCountsTodayAsTheFirstDay() {
        let records = [
            HistoryFixtures.record("start", endedAt: berlinDate(2026, 9, 29)),
            HistoryFixtures.record("before", endedAt: berlinDate(2026, 9, 28, 23, 59, 59)),
            HistoryFixtures.record("recent", endedAt: berlinDate(2026, 10, 20, 9)),
        ]
        #expect(visible(records, period: .thirtyDays) == ["recent", "start"])
    }

    @Test func allKeepsEveryRecord() {
        let records = [
            HistoryFixtures.record("old", endedAt: berlinDate(2001, 1, 1)),
            HistoryFixtures.record("new", endedAt: berlinDate(2026, 10, 28, 8)),
        ]
        #expect(SidebarHistory.windowStart(of: .all, now: now, calendar: berlin) == nil)
        #expect(visible(records, period: .all) == ["new", "old"])
    }

    @Test func showOffGivesNoRecords() {
        let records = [HistoryFixtures.record("new", endedAt: berlinDate(2026, 10, 28, 8))]
        #expect(visible(records, period: .all, show: false) == [])
    }

    @Test func recordOpenInARowIsDropped() {
        let records = [
            HistoryFixtures.record("open", ended: now.timeIntervalSince1970 - 60, resume: "claude-1"),
            HistoryFixtures.record("closed", ended: now.timeIntervalSince1970 - 120, resume: "claude-2"),
            HistoryFixtures.record("noResume", ended: now.timeIntervalSince1970 - 180),
        ]
        #expect(visible(records, period: .today, open: ["claude-1", "claude-9"]) == ["closed", "noResume"])
    }

    @Test func newestFirstAndEqualTimesKeepTheirOrder() {
        let t = now.timeIntervalSince1970
        let records = [
            HistoryFixtures.record("b", ended: t - 300),
            HistoryFixtures.record("c", ended: t - 100),
            HistoryFixtures.record("a", ended: t - 300),
            HistoryFixtures.record("d", ended: t - 200),
        ]
        #expect(visible(records, period: .today) == ["c", "d", "b", "a"])
    }
}
