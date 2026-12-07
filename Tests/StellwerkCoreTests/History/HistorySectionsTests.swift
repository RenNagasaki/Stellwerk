import Foundation
import Testing
@testable import StellwerkCore

private let berlin: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
    return calendar
}()

private func utc(_ text: String) -> Date {
    ISO8601DateFormatter().date(from: text)!
}

private func record(_ id: String, _ endedAt: String, folder: String = "/work/shop", independent: Bool = false,
                    group: GroupID? = nil) -> SessionRecord {
    HistoryFixtures.record(id, endedAt: utc(endedAt), folder: folder, independent: independent, group: group)
}

private func layout(_ sections: [HistorySection]) -> [HistorySection.Kind: [String]] {
    Dictionary(uniqueKeysWithValues: sections.map { ($0.kind, $0.records.map(\.id)) })
}

private let g1 = WorkspaceFixtures.groupID(1)
private let g2 = WorkspaceFixtures.groupID(2)

private let filterRecords = [
    record("p1", "2027-01-15T10:00:00Z", group: g1),
    record("p2", "2027-01-15T09:00:00Z"),
    record("p3", "2027-01-15T08:00:00Z", folder: "/work/tool", group: g2),
    record("i1", "2027-01-15T07:00:00Z", folder: "/scratch/s1", independent: true),
    record("i2", "2027-01-15T06:00:00Z", folder: "/work/shop", independent: true, group: g1),
]

private func filtered(_ filter: HistoryFilter) -> [String] {
    HistorySections.make(records: filterRecords, filter: filter, now: utc("2027-01-15T11:00:00Z"), calendar: berlin)
        .flatMap { $0.records.map(\.id) }
}

@Suite struct HistorySectionsTests {
    @Test func daySectionsNewestFirst() {
        // now: 2027-01-15 12:00 in Berlin (UTC+1)
        let records = [
            record("d2", "2027-01-07T07:00:00Z"),
            record("t2", "2027-01-14T23:10:00Z"),
            record("w4", "2027-01-11T09:00:00Z"),
            record("d", "2027-01-07T22:59:00Z"),
            record("y", "2027-01-14T22:50:00Z"),
            record("w7", "2027-01-07T23:00:00Z"),
            record("t1", "2027-01-15T08:00:00Z"),
            record("future", "2027-01-16T00:00:00Z"),
        ]
        let sections = HistorySections.make(records: records, now: utc("2027-01-15T11:00:00Z"), calendar: berlin)
        #expect(sections.map(\.kind) == [
            .today,
            .yesterday,
            .thisWeek(utc("2027-01-10T23:00:00Z")),
            .thisWeek(utc("2027-01-07T23:00:00Z")),
            .date(utc("2027-01-06T23:00:00Z")),
        ])
        #expect(sections.map { $0.records.map(\.id) } == [["future", "t1", "t2"], ["y"], ["w4"], ["w7"], ["d", "d2"]])
    }

    @Test func weekAcrossTheSpringClockChange() {
        // now: 2027-04-01 10:00 in Berlin (UTC+2); clocks moved forward on 2027-03-28
        let records = [
            record("before", "2027-03-28T00:30:00Z"),
            record("after", "2027-03-28T21:30:00Z"),
            record("nextDay", "2027-03-28T22:30:00Z"),
            record("sevenDays", "2027-03-24T23:00:00Z"),
            record("eightDays", "2027-03-24T22:59:59Z"),
            record("yesterday", "2027-03-30T22:00:00Z"),
            record("lastNightToday", "2027-03-31T22:00:00Z"),
        ]
        let sections = HistorySections.make(records: records, now: utc("2027-04-01T08:00:00Z"), calendar: berlin)
        #expect(sections.map(\.kind) == [
            .today,
            .yesterday,
            .thisWeek(utc("2027-03-28T22:00:00Z")),
            .thisWeek(utc("2027-03-27T23:00:00Z")),
            .thisWeek(utc("2027-03-24T23:00:00Z")),
            .date(utc("2027-03-23T23:00:00Z")),
        ])
        #expect(layout(sections)[.thisWeek(utc("2027-03-27T23:00:00Z"))] == ["after", "before"])
        #expect(sections.map { $0.records.map(\.id) } == [
            ["lastNightToday"], ["yesterday"], ["nextDay"], ["after", "before"], ["sevenDays"], ["eightDays"],
        ])
    }

    @Test func equalEndTimesKeepTheInputOrder() {
        let records = [record("a", "2027-01-15T08:00:00Z"), record("b", "2027-01-15T08:00:00Z")]
        let sections = HistorySections.make(records: records, now: utc("2027-01-15T11:00:00Z"), calendar: berlin)
        #expect(sections.map { $0.records.map(\.id) } == [["a", "b"]])
    }

    @Test func noRecordsGiveNoSections() {
        #expect(HistorySections.make(records: [], now: utc("2027-01-15T11:00:00Z"), calendar: berlin) == [])
        #expect(filtered(HistoryFilter(project: .project("/work/none"))) == [])
    }

    @Test func projectFilter() {
        #expect(filtered(HistoryFilter()) == ["p1", "p2", "p3", "i1", "i2"])
        #expect(filtered(HistoryFilter(project: .project("/work/shop"))) == ["p1", "p2"])
        #expect(filtered(HistoryFilter(project: .project("/work/shop/"))) == ["p1", "p2"])
        #expect(filtered(HistoryFilter(project: .project("/work/tool/../shop"))) == ["p1", "p2"])
        #expect(filtered(HistoryFilter(project: .project("/work/tool"))) == ["p3"])
        #expect(filtered(HistoryFilter(project: .noProject)) == ["i1", "i2"])
    }

    @Test func groupFilter() {
        #expect(filtered(HistoryFilter(group: .group(g1))) == ["p1"])
        #expect(filtered(HistoryFilter(group: .group(g2))) == ["p3"])
        #expect(filtered(HistoryFilter(group: .noGroup)) == ["p2"])
        #expect(filtered(HistoryFilter(group: .independent)) == ["i1", "i2"])
    }

    @Test func combinedFilters() {
        #expect(filtered(HistoryFilter(project: .project("/work/shop"), group: .group(g1))) == ["p1"])
        #expect(filtered(HistoryFilter(project: .project("/work/shop"), group: .noGroup)) == ["p2"])
        #expect(filtered(HistoryFilter(project: .noProject, group: .independent)) == ["i1", "i2"])
        #expect(filtered(HistoryFilter(project: .noProject, group: .noGroup)) == [])
        #expect(filtered(HistoryFilter(project: .project("/work/tool"), group: .group(g1))) == [])
    }

    @Test func matchesAgreesWithTheSections() {
        let filter = HistoryFilter(project: .project("/work/shop/"), group: .noGroup)
        #expect(filterRecords.filter(filter.matches).map(\.id) == ["p2"])
    }
}
