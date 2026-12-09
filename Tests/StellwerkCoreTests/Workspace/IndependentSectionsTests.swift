import Foundation
import Testing
@testable import StellwerkCore

private let backend = SessionGroup(id: WorkspaceFixtures.groupID(1), name: "Backend", color: .palette(.blue))
private let gone = WorkspaceFixtures.groupID(9)
private let groups = [backend]

private let summaries = [
    WorkspaceFixtures.summary("p1", name: "Fix login", project: "/u/api"),
    WorkspaceFixtures.summary("i1", name: "Mac problems", project: "/h/claude-sessions/2026-12-06-mac", independent: true),
    WorkspaceFixtures.summary("p2", name: "Docs", project: "/u/web", status: .waiting(.question)),
    WorkspaceFixtures.summary("i2", name: "Quick question", project: "/h/claude-sessions/2026-12-06-q", independent: true),
]

private func tokens(_ sections: [SidebarSection]) -> [[String]] {
    sections.map { $0.sessions.map(\.token) }
}

private func sections(_ membership: Membership, sort: SortMode = .groups, query: String = "") -> [SidebarSection] {
    SidebarSections.make(summaries: summaries, groups: groups, membership: membership, sort: sort, query: query)
}

@Suite struct SessionBucketTests {
    @Test func groupUngroupedAndIndependent() {
        let membership: Membership = ["a": backend.id]
        #expect(SessionBucket.of(token: "a", isIndependent: false, membership: membership, groups: groups)
            == .group(backend.id))
        #expect(SessionBucket.of(token: "b", isIndependent: false, membership: membership, groups: groups) == .ungrouped)
        #expect(SessionBucket.of(token: "c", isIndependent: true, membership: membership, groups: groups) == .independent)
    }

    @Test func independentSessionInAnExistingGroupIsInThatGroup() {
        #expect(SessionBucket.of(token: "i", isIndependent: true, membership: ["i": backend.id], groups: groups)
            == .group(backend.id))
    }

    @Test func membershipOfADissolvedGroupFallsBackByTheLaunchFlag() {
        let membership: Membership = ["i": gone, "p": gone]
        #expect(SessionBucket.of(token: "i", isIndependent: true, membership: membership, groups: groups) == .independent)
        #expect(SessionBucket.of(token: "p", isIndependent: false, membership: membership, groups: groups) == .ungrouped)
    }
}

@Suite struct IndependentSectionsTests {
    @Test func independentFirstThenGroupsThenUngrouped() {
        let result = sections(["p1": backend.id])
        #expect(result.map(\.key) == [.independent, .group(backend.id), .ungrouped])
        #expect(tokens(result) == [["i1", "i2"], ["p1"], ["p2"]])
    }

    @Test func noIndependentSectionWhenEmpty() {
        let result = sections(["i1": backend.id, "i2": backend.id])
        #expect(result.map(\.key) == [.group(backend.id), .ungrouped])
        #expect(tokens(result) == [["i1", "i2"], ["p1", "p2"]])
    }

    @Test func dissolvedGroupMembershipShowsInIndependentAgain() {
        let result = sections(["i1": gone, "p1": gone])
        #expect(result.map(\.key) == [.independent, .group(backend.id), .ungrouped])
        #expect(tokens(result) == [["i1", "i2"], [], ["p1", "p2"]])
    }

    @Test func projectsSortHasOneIndependentSectionFirst() {
        let result = sections(["i1": backend.id], sort: .projects)
        #expect(result.map(\.key) == [
            .independent, .project(path: "/u/api", label: "api"), .project(path: "/u/web", label: "web"),
        ])
        #expect(tokens(result) == [["i1", "i2"], ["p1"], ["p2"]])
    }

    @Test func searchFindsIndependentSessionsByName() {
        let result = sections([:], query: "quick")
        #expect(result.map(\.key) == [.independent])
        #expect(tokens(result) == [["i2"]])
    }

    @Test func searchDoesNotMatchTheFolderOfIndependentSessions() {
        #expect(sections([:], sort: .projects, query: "2026-12-06").isEmpty)
    }

    @Test func statusSortIgnoresBuckets() {
        let result = sections([:], sort: .status)
        #expect(result.map(\.key) == [.status(.waiting), .status(.running)])
        #expect(tokens(result) == [["p2"], ["p1", "i1", "i2"]])
    }
}

@Suite struct IndependentLayoutTests {
    private func resolve(_ source: LayoutSource, membership: Membership) -> [String] {
        SplitContent.resolve(layout: SavedLayout(name: "x", source: source), summaries: summaries,
                             membership: membership, groups: groups, columns: SplitColumns())
    }

    @Test func independentAndUngroupedSourcesNeverMix() {
        let membership: Membership = ["i1": backend.id]
        #expect(resolve(.independent, membership: membership) == ["i2"])
        #expect(resolve(.ungrouped, membership: membership) == ["p1", "p2"])
        #expect(resolve(.group(backend.id), membership: membership) == ["i1"])
    }

    @Test func dissolvedGroupMembershipCountsAsItsBucket() {
        let membership: Membership = ["i1": gone, "p1": gone]
        #expect(resolve(.independent, membership: membership) == ["i1", "i2"])
        #expect(resolve(.ungrouped, membership: membership) == ["p1", "p2"])
        #expect(resolve(.group(gone), membership: membership) == [])
    }

    @Test func independentSourceRoundTrips() throws {
        let layout = SavedLayout(name: "Loose", source: .independent, columns: 3)
        let data = try JSONEncoder().encode(layout)
        #expect(String(decoding: data, as: UTF8.self).contains(#""kind":"independent""#))
        #expect(try JSONDecoder().decode(SavedLayout.self, from: data).source == .independent)
    }
}

@Suite struct UsageDisplayTests {
    @Test func tokensOffHidesTokensAndCost() {
        let shown = UsageDisplay.visible(tokens: 1200, cost: 0.5, settings: AppSettings(showTokens: false, showCost: true))
        #expect(shown.tokens == nil)
        #expect(shown.cost == nil)
    }

    @Test func tokensOnDollarsOffShowsTokensOnly() {
        let shown = UsageDisplay.visible(tokens: 1200, cost: 0.5, settings: AppSettings(showTokens: true, showCost: false))
        #expect(shown.tokens == 1200)
        #expect(shown.cost == nil)
    }

    @Test func bothOnShowsBoth() {
        let shown = UsageDisplay.visible(tokens: 1200, cost: 0.5, settings: AppSettings(showTokens: true, showCost: true))
        #expect(shown.tokens == 1200)
        #expect(shown.cost == 0.5)
    }

    @Test func missingValuesStayMissing() {
        let shown = UsageDisplay.visible(tokens: nil, cost: nil, settings: AppSettings(showTokens: true, showCost: true))
        #expect(shown.tokens == nil)
        #expect(shown.cost == nil)
        let costOnly = UsageDisplay.visible(tokens: nil, cost: 0.25, settings: AppSettings(showCost: true))
        #expect(costOnly.tokens == nil)
        #expect(costOnly.cost == 0.25)
    }
}

@Suite struct PathDisplayTests {
    @Test func homeAndBelowUseTilde() {
        #expect(PathDisplay.abbreviate("/Users/example", home: "/Users/example") == "~")
        #expect(PathDisplay.abbreviate("/Users/example/code/api", home: "/Users/example/") == "~/code/api")
    }

    @Test func otherPathsStayAbsolute() {
        #expect(PathDisplay.abbreviate("/Users/examples/code", home: "/Users/example") == "/Users/examples/code")
        #expect(PathDisplay.abbreviate("/opt/work", home: "/Users/example") == "/opt/work")
        #expect(PathDisplay.abbreviate("/", home: "/Users/example") == "/")
    }
}
