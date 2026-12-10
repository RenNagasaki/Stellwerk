import Foundation
import Testing
@testable import StellwerkCore

private let reset = Date(timeIntervalSince1970: 1_800_003_600)

private func plan(
    _ rows: [OpenSession],
    missing: Set<String> = [],
    elsewhere: Set<String> = [],
    selection: String? = nil
) -> (steps: [RestoreStep], selection: String?) {
    RestorePlan.make(
        rows: rows,
        folderExists: { !missing.contains($0) },
        runningElsewhere: elsewhere,
        savedSelection: selection
    )
}

@Suite struct RestorePlanTests {
    @Test func runningPromptedRowResumesItsID() {
        #expect(plan([openRow("a", resume: "ra")]).steps == [.launch(resume: "ra")])
    }

    @Test func runningUnpromptedRowLaunchesPlainly() {
        #expect(plan([openRow("a", resume: "fresh", isPrompted: false)]).steps == [.launch(resume: nil)])
    }

    @Test func runningPromptedRowWithoutResumableIDLaunchesPlainly() {
        #expect(plan([openRow("a", resume: nil)]).steps == [.launch(resume: nil)])
    }

    @Test func pendingPauseBecomesDormantPaused() {
        #expect(plan([openRow("a", resume: "ra", pausePending: true)]).steps == [.dormant(.paused)])
    }

    @Test func interruptedLimitBecomesDormantLimitWithItsReset() {
        let row = openRow("a", resume: "ra", outcome: .limit, limitInterrupted: true, limitResetsAt: reset)
        #expect(plan([row]).steps == [.dormant(.limit(resetsAt: reset))])
    }

    @Test func interruptedLimitWithoutKnownResetKeepsNil() {
        let row = openRow("a", resume: "ra", outcome: .limit, limitInterrupted: true)
        #expect(plan([row]).steps == [.dormant(.limit(resetsAt: nil))])
    }

    @Test func limitWithoutInterruptedTurnLaunches() {
        let row = openRow("a", resume: "ra", outcome: .limit, limitResetsAt: reset)
        #expect(plan([row]).steps == [.launch(resume: "ra")])
    }

    @Test func pendingPauseWinsOverAnInterruptedLimit() {
        let row = openRow("a", resume: "ra", pausePending: true, limitInterrupted: true, limitResetsAt: reset)
        #expect(plan([row]).steps == [.dormant(.paused)])
    }

    @Test func pausedRowStaysPaused() {
        #expect(plan([openRow("a", resume: "ra", outcome: .paused, wasRunning: false)]).steps == [.dormant(.paused)])
    }

    @Test(arguments: [SessionOutcome.done, .stopped, .error, .limit])
    func endedRowIsDormantEnded(outcome: SessionOutcome) {
        #expect(plan([openRow("a", resume: "ra", outcome: outcome, wasRunning: false)]).steps == [.dormant(.ended)])
    }

    @Test func endedUnpromptedRowIsDormantEnded() {
        #expect(plan([openRow("a", wasRunning: false, isPrompted: false)]).steps == [.dormant(.ended)])
    }

    @Test func endedRowIsNotCheckedForRunningElsewhere() {
        let row = openRow("a", resume: "ra", wasRunning: false)
        #expect(plan([row], elsewhere: ["ra"]).steps == [.dormant(.ended)])
    }

    @Test func launchingPromptedRowRunningElsewhereGoesToTheOffer() {
        #expect(plan([openRow("a", resume: "ra")], elsewhere: ["ra"]).steps == [.toOffer])
    }

    @Test func launchingUnpromptedRowRunningElsewhereIsDropped() {
        #expect(plan([openRow("a", resume: "ra", isPrompted: false)], elsewhere: ["ra"]).steps == [.drop])
    }

    @Test func folderGoneSendsPromptedRowsToTheHistoryAndDropsUnprompted() {
        let rows = [
            openRow("a", resume: "ra", folder: "/gone"),
            openRow("b", folder: "/gone", isPrompted: false),
            openRow("c", resume: "rc", folder: "/gone", outcome: .paused, wasRunning: false),
        ]
        #expect(plan(rows, missing: ["/gone"], elsewhere: ["ra"]).steps == [.toHistory, .drop, .toHistory])
    }

    @Test func stepsFollowTheRowOrder() {
        let rows = [
            openRow("a", resume: "ra"),
            openRow("b", outcome: .paused, wasRunning: false),
            openRow("c", resume: "rc"),
            openRow("d", wasRunning: false, isPrompted: false),
        ]
        #expect(plan(rows, elsewhere: ["rc"]).steps == [
            .launch(resume: "ra"), .dormant(.paused), .toOffer, .dormant(.ended),
        ])
    }

    @Test func savedSelectionIsKeptWhenItsRowIsRestored() {
        let rows = [openRow("a", resume: "ra"), openRow("b", outcome: .paused, wasRunning: false)]
        #expect(plan(rows, selection: "b").selection == "b")
    }

    @Test func selectionFallsBackToTheFirstRestoredRow() {
        let rows = [
            openRow("a", resume: "ra"),
            openRow("b", resume: "rb"),
            openRow("c", wasRunning: false),
        ]
        #expect(plan(rows, elsewhere: ["ra"], selection: "a").selection == "b")
        #expect(plan(rows, selection: "unknown").selection == "a")
        #expect(plan(rows, selection: nil).selection == "a")
    }

    @Test func noRestoredRowMeansNoSelection() {
        let rows = [openRow("a", resume: "ra")]
        #expect(plan(rows, elsewhere: ["ra"], selection: "a").selection == nil)
        #expect(plan([]).steps.isEmpty)
        #expect(plan([], selection: "a").selection == nil)
    }
}
