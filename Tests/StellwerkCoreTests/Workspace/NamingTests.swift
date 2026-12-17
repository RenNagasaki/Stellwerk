import Foundation
import Testing
@testable import StellwerkCore

@Suite struct SessionNamingTests {
    @Test func userNameWins() {
        #expect(SessionNaming.displayName(userName: "Mine", claudeTitle: "Fix login", folder: "/x/demo") == "Mine")
    }

    @Test func claudeTitleBeforeFolder() {
        #expect(SessionNaming.displayName(userName: nil, claudeTitle: "Fix login", folder: "/x/demo") == "Fix login")
        #expect(SessionNaming.displayName(userName: "  ", claudeTitle: "Fix login", folder: "/x/demo") == "Fix login")
    }

    @Test func folderNameLast() {
        #expect(SessionNaming.displayName(userName: nil, claudeTitle: nil, folder: "/x/demo/") == "demo")
        #expect(SessionNaming.displayName(userName: "", claudeTitle: " ", folder: "/x/demo") == "demo")
        #expect(SessionNaming.displayName(userName: nil, claudeTitle: nil, folder: "/") == "/")
    }
}

@Suite struct RenameRulesTests {
    @Test func blankInputClearsTheUserName() {
        #expect(SessionNaming.userName(current: "Mine", renamedTo: "  \n", shown: "Mine") == nil)
    }

    @Test func unchangedShownNameIsNotPinned() {
        #expect(SessionNaming.userName(current: nil, renamedTo: " Touch marker.txt ", shown: "Touch marker.txt") == nil)
    }

    @Test func newNameIsTrimmedAndPinned() {
        #expect(SessionNaming.userName(current: nil, renamedTo: "  Checkout ", shown: "Touch marker.txt") == "Checkout")
    }

    @Test func existingUserNameStaysPinnedWhenResubmitted() {
        #expect(SessionNaming.userName(current: "Checkout", renamedTo: "Checkout", shown: "Checkout") == "Checkout")
    }

    @Test func groupNamesSkipTakenOnes() {
        let numbered: (Int) -> String = { "New group \($0)" }
        #expect(SessionNaming.nextGroupName(existing: [], first: "New group", numbered: numbered) == "New group")
        #expect(SessionNaming.nextGroupName(existing: ["New group"], first: "New group", numbered: numbered)
            == "New group 2")
        #expect(SessionNaming.nextGroupName(
            existing: ["New group", "New group 2", "New group 4"], first: "New group", numbered: numbered
        ) == "New group 3")
    }
}

@Suite struct ProjectLabelsTests {
    @Test func lastComponentWhenUnique() {
        let labels = ProjectLabels.make(["/u/code/api", "/u/code/web"])
        #expect(labels == ["/u/code/api": "api", "/u/code/web": "web"])
    }

    @Test func samePathTwiceKeepsOneLabel() {
        let labels = ProjectLabels.make(["/u/code/api", "/u/code/api", "/u/code/api/"])
        #expect(labels == ["/u/code/api": "api", "/u/code/api/": "api"])
    }

    @Test func addsParentsUntilUnique() {
        let labels = ProjectLabels.make(["/a/x/p", "/b/x/p", "/c/q"])
        #expect(labels == ["/a/x/p": "a/x/p", "/b/x/p": "b/x/p", "/c/q": "q"])
    }

    @Test func shorterPathStopsAtItsRoot() {
        let labels = ProjectLabels.make(["/x/p", "/a/x/p"])
        #expect(labels == ["/x/p": "x/p", "/a/x/p": "a/x/p"])
    }

    @Test func onlyClashingPathsGrow() {
        let labels = ProjectLabels.make(["/a/p", "/b/p", "/a/r"])
        #expect(labels == ["/a/p": "a/p", "/b/p": "b/p", "/a/r": "r"])
    }

    @Test func emptyInput() {
        #expect(ProjectLabels.make([]) == [:])
    }
}

@Suite struct AccountLimitsTests {
    private func snapshot(_ id: String, fiveHour: Double?, sevenDay: Double? = nil) -> StatusLineSnapshot {
        let reset = Date(timeIntervalSince1970: 1_796_521_800)
        return StatusLineSnapshot(
            sessionID: id, modelID: nil, modelDisplayName: nil, totalCostUSD: nil, totalInputTokens: nil,
            totalOutputTokens: nil, contextUsedPercentage: nil,
            fiveHour: fiveHour.map { RateLimitWindow(usedPercentage: $0, resetsAt: reset) },
            sevenDay: sevenDay.map { RateLimitWindow(usedPercentage: $0, resetsAt: reset) }
        )
    }

    @Test func newestOfThreeWins() {
        let t = WorkspaceFixtures.start
        let result = AccountLimits.newest([
            (snapshot("a", fiveHour: 10), receivedAt: t),
            (snapshot("b", fiveHour: 30), receivedAt: t.addingTimeInterval(20)),
            (snapshot("c", fiveHour: 20), receivedAt: t.addingTimeInterval(10)),
        ])
        #expect(result?.sessionID == "b")
    }

    @Test func newerSnapshotWithoutWindowsIsSkipped() {
        let t = WorkspaceFixtures.start
        let result = AccountLimits.newest([
            (snapshot("a", fiveHour: nil, sevenDay: 40), receivedAt: t),
            (snapshot("b", fiveHour: nil), receivedAt: t.addingTimeInterval(60)),
        ])
        #expect(result?.sessionID == "a")
    }

    @Test func emptyOrNoWindowsIsNil() {
        #expect(AccountLimits.newest([]) == nil)
        #expect(AccountLimits.newest([(snapshot("a", fiveHour: nil), receivedAt: WorkspaceFixtures.start)]) == nil)
    }
}
