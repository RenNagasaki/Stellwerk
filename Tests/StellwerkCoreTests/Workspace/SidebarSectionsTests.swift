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
}
