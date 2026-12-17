import Foundation
import Testing
@testable import StellwerkCore

private let backend = SessionGroup(id: WorkspaceFixtures.groupID(1), name: "Backend", color: .palette(.blue))
private let docs = SessionGroup(id: WorkspaceFixtures.groupID(2), name: "Übersicht", color: .palette(.amber))
private let empty = SessionGroup(id: WorkspaceFixtures.groupID(3), name: "Empty", color: .palette(.green))
private let groups = [backend, docs, empty]

private let summaries = [
    WorkspaceFixtures.summary("t1", name: "Fix login", project: "/u/a/api", status: .running),
    WorkspaceFixtures.summary("t2", name: "Write docs", project: "/u/b/api", status: .waiting(.question)),
    WorkspaceFixtures.summary("t3", name: "Refactor", project: "/u/web", status: .done),
    WorkspaceFixtures.summary("t4", name: "Café menu", project: "/u/a/api", status: .error(.exited(1))),
    WorkspaceFixtures.summary("t5", name: "Idle", project: "/u/web", status: .waiting(.permission(tool: "Bash"))),
]

private let membership: Membership = ["t1": backend.id, "t4": backend.id, "t2": docs.id, "t5": WorkspaceFixtures.groupID(9)]

private func tokens(_ sections: [SidebarSection]) -> [[String]] {
    sections.map { $0.sessions.map(\.token) }
}

private func record(_ id: String, name: String? = nil, ended: TimeInterval, folder: String,
                    independent: Bool = false, group: GroupID? = nil) -> SessionRecord {
    var record = HistoryFixtures.record(id, ended: 1_800_000_000 + ended, folder: folder, independent: independent,
                                        group: group)
    record.name = name ?? id
    return record
}

private let h1 = record("h1", name: "Old login", ended: 500, folder: "/u/a/api", group: backend.id)
private let h2 = record("h2", name: "Lost group", ended: 400, folder: "/u/web", group: WorkspaceFixtures.groupID(7))
private let h3 = record("h3", name: "Scratch", ended: 300, folder: "/s/one", independent: true,
                        group: WorkspaceFixtures.groupID(8))
private let h4 = record("h4", name: "Notes", ended: 200, folder: "/s/two", independent: true, group: docs.id)
private let h5 = record("h5", name: "Old shop", ended: 100, folder: "/u/c/api/")
private let history = [h4, h1, h5, h3, h2]

private func make(_ sort: SortMode, query: String = "", summaries: [SessionSummary] = summaries) -> [SidebarSection] {
    SidebarSections.make(summaries: summaries, groups: groups, membership: membership, sort: sort, query: query,
                         history: history)
}

private func historyIDs(_ sections: [SidebarSection]) -> [[String]] {
    sections.map { $0.history.map(\.id) }
}

private func keys(_ sections: [SidebarSection]) -> [SectionKey] {
    sections.map(\.id)
}

@Suite struct SidebarSectionsTests {
    @Test func groupsInOrderWithEmptyGroupAndUngroupedLast() {
        let sections = SidebarSections.make(summaries: summaries, groups: groups, membership: membership, sort: .groups)
        #expect(sections.map(\.key) == [.group(backend.id), .group(docs.id), .group(empty.id), .ungrouped])
        #expect(tokens(sections) == [["t1", "t4"], ["t2"], [], ["t3", "t5"]])
    }

    @Test func ungroupedHiddenWhenEmpty() {
        let all: Membership = ["t1": backend.id, "t2": backend.id, "t3": backend.id, "t4": backend.id, "t5": docs.id]
        let sections = SidebarSections.make(summaries: summaries, groups: groups, membership: all, sort: .groups)
        #expect(sections.map(\.key) == [.group(backend.id), .group(docs.id), .group(empty.id)])
    }

    @Test func noGroupsAndNoSessions() {
        #expect(SidebarSections.make(summaries: [], groups: [], membership: [:], sort: .groups).isEmpty)
        #expect(SidebarSections.make(summaries: [], groups: [], membership: [:], sort: .status).isEmpty)
    }

    @Test func countsPerSection() {
        let sections = SidebarSections.make(summaries: summaries, groups: groups, membership: membership, sort: .groups)
        #expect(sections[0].counts[.running] == 1)
        #expect(sections[0].counts[.error] == 1)
        #expect(sections[0].counts.total == 2)
        #expect(sections[3].counts[.waiting] == 1)
        #expect(sections[3].counts[.done] == 1)
        #expect(sections[2].counts.total == 0)
        #expect(sections[0].counts.nonEmpty.map(\.category) == [.error, .running])
    }

    @Test func projectsByLabelWithDuplicateFolderNames() {
        let sections = SidebarSections.make(summaries: summaries, groups: groups, membership: membership, sort: .projects)
        #expect(sections.map(\.key) == [
            .project(path: "/u/a/api", label: "a/api"),
            .project(path: "/u/b/api", label: "b/api"),
            .project(path: "/u/web", label: "web"),
        ])
        #expect(tokens(sections) == [["t1", "t4"], ["t2"], ["t3", "t5"]])
    }

    @Test func statusInCategoryOrderWithoutEmptyCategories() {
        let sections = SidebarSections.make(summaries: summaries, groups: groups, membership: membership, sort: .status)
        #expect(sections.map(\.key) == [.status(.waiting), .status(.error), .status(.running), .status(.done)])
        #expect(tokens(sections) == [["t2", "t5"], ["t4"], ["t1"], ["t3"]])
    }

    @Test func statusCategoryOrder() {
        let statuses: [SessionStatus] = [.paused, .done, .running, .limit(resetsAt: nil), .error(.signaled(nil)),
                                         .waiting(.elicitation)]
        #expect(statuses.map(StatusCategory.init).sorted() == [.waiting, .error, .limit, .running, .done, .paused])
    }

    @Test func searchMatchesNameCaseInsensitive() {
        let sections = SidebarSections.make(summaries: summaries, groups: groups, membership: membership,
                                            sort: .groups, query: "  FIX ")
        #expect(sections.map(\.key) == [.group(backend.id)])
        #expect(tokens(sections) == [["t1"]])
    }

    @Test func searchMatchesProjectLabel() {
        let sections = SidebarSections.make(summaries: summaries, groups: groups, membership: membership,
                                            sort: .projects, query: "b/api")
        #expect(tokens(sections) == [["t2"]])
        let web = SidebarSections.make(summaries: summaries, groups: groups, membership: membership,
                                       sort: .status, query: "web")
        #expect(tokens(web) == [["t5"], ["t3"]])
    }

    @Test func searchMatchesGroupNameAndIgnoresDiacritics() {
        let sections = SidebarSections.make(summaries: summaries, groups: groups, membership: membership,
                                            sort: .groups, query: "Ubersicht")
        #expect(sections.map(\.key) == [.group(docs.id)])
        #expect(tokens(sections) == [["t2"]])
        let cafe = SidebarSections.make(summaries: summaries, groups: groups, membership: membership,
                                        sort: .groups, query: "cafe")
        #expect(tokens(cafe) == [["t4"]])
    }

    @Test func searchWithoutHits() {
        let sections = SidebarSections.make(summaries: summaries, groups: groups, membership: membership,
                                            sort: .groups, query: "nothing here")
        #expect(sections.isEmpty)
    }

    @Test func orderFollowsSections() {
        let sections = SidebarSections.make(summaries: summaries, groups: groups, membership: membership, sort: .status)
        #expect(SidebarSections.order(of: sections) == ["t2", "t5", "t4", "t1", "t3"])
    }

    @Test func groupsPlaceHistoryByExistingGroupElseIndependentElseUngrouped() {
        let sections = make(.groups)
        #expect(keys(sections) == [.independent, .group(backend.id), .group(docs.id), .group(empty.id), .ungrouped])
        #expect(tokens(sections) == [[], ["t1", "t4"], ["t2"], [], ["t3", "t5"]])
        #expect(historyIDs(sections) == [["h3"], ["h1"], ["h4"], [], ["h2", "h5"]])
    }

    @Test func rowCountHoldsHistoryAndCountsStayOverOpenSessions() {
        let sections = make(.groups)
        #expect(sections.map(\.rowCount) == [1, 3, 2, 0, 4])
        #expect(sections.map(\.counts.total) == [0, 2, 1, 0, 2])
        #expect(sections[0].counts[.ended] == 0)
    }

    @Test func sectionsWithOnlyHistoryRowsAreShown() {
        let sections = make(.groups, summaries: [])
        #expect(keys(sections) == [.independent, .group(backend.id), .group(docs.id), .group(empty.id), .ungrouped])
        #expect(tokens(sections) == [[], [], [], [], []])
        #expect(historyIDs(sections) == [["h3"], ["h1"], ["h4"], [], ["h2", "h5"]])
    }

    @Test func withoutHistoryThereUngroupedAndIndependentStayHidden() {
        let sections = SidebarSections.make(summaries: [], groups: groups, membership: [:], sort: .groups,
                                            history: [h1])
        #expect(keys(sections) == [.group(backend.id), .group(docs.id), .group(empty.id)])
        #expect(historyIDs(sections) == [["h1"], [], []])
    }

    @Test func projectsPlaceIndependentRecordsInIndependentAndOthersByFolder() {
        let sections = make(.projects)
        #expect(keys(sections) == [
            .independent,
            .project(path: "/u/a/api", label: "a/api"),
            .project(path: "/u/b/api", label: "b/api"),
            .project(path: "/u/c/api/", label: "c/api"),
            .project(path: "/u/web", label: "web"),
        ])
        #expect(tokens(sections) == [[], ["t1", "t4"], ["t2"], [], ["t3", "t5"]])
        #expect(historyIDs(sections) == [["h3", "h4"], ["h1"], [], ["h5"], ["h2"]])
    }

    @Test func projectsMergeSpellingsOfOneFolder() {
        let slash = record("h6", ended: 600, folder: "/u/web/")
        let sections = SidebarSections.make(summaries: [summaries[2]], groups: groups, membership: [:],
                                            sort: .projects, history: [slash])
        #expect(keys(sections) == [.project(path: "/u/web", label: "web")])
        #expect(tokens(sections) == [["t3"]])
        #expect(historyIDs(sections) == [["h6"]])
    }

    @Test func statusPutsAllHistoryIntoEndedAfterOpenEndedSessions() {
        let ended = WorkspaceFixtures.summary("t6", name: "Stopped", project: "/u/web", status: .ended)
        let sections = make(.status, summaries: summaries + [ended])
        #expect(keys(sections) == [.status(.waiting), .status(.error), .status(.running), .status(.done),
                                   .status(.ended)])
        #expect(tokens(sections).last == ["t6"])
        #expect(historyIDs(sections) == [[], [], [], [], ["h1", "h2", "h3", "h4", "h5"]])
    }

    @Test func statusShowsEndedForHistoryAlone() {
        let sections = make(.status, summaries: [])
        #expect(keys(sections) == [.status(.ended)])
        #expect(sections[0].rowCount == 5)
    }

    @Test(arguments: [SortMode.groups, .projects, .status])
    func historyIsNewestFirst(sort: SortMode) {
        let plain = [h5, h3, h1, h2, h4].map { record in
            var copy = record
            copy.groupID = nil
            copy.isIndependent = false
            copy.folder = "/u/web"
            return copy
        }
        let sections = SidebarSections.make(summaries: [], groups: [], membership: [:], sort: sort, history: plain)
        #expect(historyIDs(sections) == [["h1", "h2", "h3", "h4", "h5"]])
    }

    @Test func searchMatchesRecordName() {
        let sections = make(.groups, query: "old SHOP")
        #expect(keys(sections) == [.ungrouped])
        #expect(tokens(sections) == [[]])
        #expect(historyIDs(sections) == [["h5"]])
    }

    @Test func searchMatchesRecordProjectLabelButNotForIndependentRecords() {
        let sections = make(.projects, query: "c/api")
        #expect(keys(sections) == [.project(path: "/u/c/api/", label: "c/api")])
        #expect(historyIDs(sections) == [["h5"]])
        #expect(make(.projects, query: "one").isEmpty)
    }

    @Test func searchMatchesRecordGroupName() {
        let sections = make(.groups, query: "ubersicht")
        #expect(keys(sections) == [.group(docs.id)])
        #expect(tokens(sections) == [["t2"]])
        #expect(historyIDs(sections) == [["h4"]])
        let login = make(.status, query: "login")
        #expect(keys(login) == [.status(.running), .status(.ended)])
        #expect(historyIDs(login) == [[], ["h1"]])
    }

    @Test func searchDropsSectionsWithNeitherSessionsNorHistory() {
        let sections = make(.groups, query: "backend")
        #expect(keys(sections) == [.group(backend.id)])
        #expect(sections[0].rowCount == 3)
        #expect(make(.groups, query: "nothing here").isEmpty)
    }

    @Test func orderCoversOpenSessionsOnly() {
        #expect(SidebarSections.order(of: make(.groups)) == ["t1", "t4", "t2", "t3", "t5"])
        #expect(SidebarSections.order(of: make(.groups, summaries: [])) == [])
    }

    @Test func projectLabelsSpanOpenAndHistoryFoldersInBothSpellings() {
        let labels = SidebarSections.projectLabels(
            summaries: [WorkspaceFixtures.summary("t1", project: "/u/a/api"),
                        WorkspaceFixtures.summary("t2", project: "/x/api", independent: true)],
            history: [record("r1", ended: 0, folder: "/u/b/api/"),
                      record("r2", ended: 0, folder: "/u/a/api/"),
                      record("r3", ended: 0, folder: "/y/api", independent: true)]
        )
        #expect(labels == ["/u/a/api": "a/api", "/u/a/api/": "a/api", "/u/b/api": "b/api", "/u/b/api/": "b/api"])
    }

    @Test func projectLabelsOfOpenSessionsAloneMatchTheOldMap() {
        let labels = SidebarSections.projectLabels(summaries: summaries, history: [])
        #expect(labels == ["/u/a/api": "a/api", "/u/b/api": "b/api", "/u/web": "web"])
    }
}

@Suite struct SidebarListItemTests {
    @Test func statusSortFlattensHeadersRowsThenHistory() {
        let ids = SidebarListItem.items(make(.status)).map(\.id)
        #expect(ids == [
            .header(.status(.waiting)), .session("t2"), .session("t5"),
            .header(.status(.error)), .session("t4"),
            .header(.status(.running)), .session("t1"),
            .header(.status(.done)), .session("t3"),
            .header(.status(.ended)), .history("h1"), .history("h2"), .history("h3"), .history("h4"), .history("h5"),
        ])
    }

    @Test func historyRecordWithASessionTokenAsIDKeepsItsOwnIdentity() {
        let open = [WorkspaceFixtures.summary("same", name: "Open", project: "/u/web", status: .ended)]
        let ended = record("same", ended: 0, folder: "/u/web")
        let sections = SidebarSections.make(summaries: open, groups: [], membership: [:], sort: .status, history: [ended])
        let ids = SidebarListItem.items(sections).map(\.id)
        #expect(ids == [.header(.status(.ended)), .session("same"), .history("same")])
        #expect(Set(ids).count == ids.count)
    }

    @Test func noSectionsNoItems() {
        #expect(SidebarListItem.items([]).isEmpty)
    }
}
