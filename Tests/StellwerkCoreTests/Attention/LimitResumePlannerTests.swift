import Foundation
import Testing
@testable import StellwerkCore

private let reset = Date(timeIntervalSince1970: 1_796_461_200)
private let resumeAt = reset.addingTimeInterval(60)

private func candidate(
    _ token: String = "a",
    status: SessionStatus = .limit(resetsAt: reset),
    processRunning: Bool = true,
    interrupted: Bool = true,
    pausePending: Bool = false,
    reset candidateReset: Date? = reset,
    optedOut: Bool = false,
    lastAutoResumeReset: Date? = nil,
    dormant: Bool = false
) -> LimitCandidate {
    LimitCandidate(
        token: token,
        status: status,
        processRunning: processRunning,
        interrupted: interrupted,
        pausePending: pausePending,
        reset: candidateReset,
        optedOut: optedOut,
        lastAutoResumeReset: lastAutoResumeReset,
        dormant: dormant
    )
}

@Suite struct LimitResumePlannerTests {
    @Test func graceIsSixtySeconds() {
        #expect(LimitResumePlanner.grace == 60)
    }

    @Test func dueExactlyAtResetPlusGrace() {
        let plan = LimitResumePlanner.evaluate(sessions: [candidate()], autoResume: true, now: resumeAt)

        #expect(plan == LimitResumePlan(due: ["a"], scheduled: ["a": resumeAt]))
    }

    @Test func scheduledButNotDueOneSecondBefore() {
        let plan = LimitResumePlanner.evaluate(
            sessions: [candidate()], autoResume: true, now: resumeAt.addingTimeInterval(-1)
        )

        #expect(plan == LimitResumePlan(due: [], scheduled: ["a": resumeAt]))
    }

    @Test func dueAfterAMacSleptPastTheReset() {
        let plan = LimitResumePlanner.evaluate(
            sessions: [candidate()], autoResume: true, now: reset.addingTimeInterval(7_200)
        )

        #expect(plan.due == ["a"])
    }

    @Test(arguments: [
        ("not interrupted", candidate(interrupted: false)),
        ("pause pending", candidate(pausePending: true)),
        ("opted out", candidate(optedOut: true)),
        ("paused", candidate(status: .paused)),
        ("running again", candidate(status: .running)),
        ("process ended", candidate(processRunning: false)),
        ("unknown reset", candidate(status: .limit(resetsAt: nil), reset: nil)),
        ("same reset already used", candidate(lastAutoResumeReset: reset)),
    ])
    func notScheduled(label: String, session: LimitCandidate) {
        let plan = LimitResumePlanner.evaluate(sessions: [session], autoResume: true, now: resumeAt)

        #expect(plan == LimitResumePlan(due: [], scheduled: [:]), "\(label)")
    }

    @Test func settingOffSchedulesNothing() {
        let plan = LimitResumePlanner.evaluate(sessions: [candidate()], autoResume: false, now: resumeAt)

        #expect(plan == LimitResumePlan(due: [], scheduled: [:]))
    }

    @Test func newResetAfterAFailedResumeIsScheduledAgain() {
        let nextReset = reset.addingTimeInterval(18_000)
        let session = candidate(
            status: .limit(resetsAt: nextReset), reset: nextReset, lastAutoResumeReset: reset
        )

        let plan = LimitResumePlanner.evaluate(sessions: [session], autoResume: true, now: resumeAt)

        #expect(plan == LimitResumePlan(due: [], scheduled: ["a": nextReset.addingTimeInterval(60)]))
    }

    @Test func dueKeepsInputOrderAndSkipsSessionsNotYetDue() {
        let later = reset.addingTimeInterval(600)
        let sessions = [
            candidate("c"),
            candidate("later", reset: later),
            candidate("a"),
            candidate("skipped", optedOut: true),
        ]

        let plan = LimitResumePlanner.evaluate(sessions: sessions, autoResume: true, now: resumeAt)

        #expect(plan == LimitResumePlan(
            due: ["c", "a"],
            scheduled: ["c": resumeAt, "a": resumeAt, "later": later.addingTimeInterval(60)]
        ))
    }

    @Test func dormantInterruptedLimitRowIsPlannedAtResetPlusGrace() {
        let row = candidate("d", processRunning: false, dormant: true)
        let before = LimitResumePlanner.evaluate(sessions: [row], autoResume: true, now: resumeAt.addingTimeInterval(-1))
        let at = LimitResumePlanner.evaluate(sessions: [row], autoResume: true, now: resumeAt)

        #expect(before == LimitResumePlan(due: [], scheduled: ["d": resumeAt]))
        #expect(at == LimitResumePlan(due: ["d"], scheduled: ["d": resumeAt]))
    }

    @Test func dormantRowFollowsTheSameRulesAsARunningOne() {
        let rows = [
            candidate("opted", processRunning: false, optedOut: true, dormant: true),
            candidate("done", processRunning: false, lastAutoResumeReset: reset, dormant: true),
            candidate("noReset", processRunning: false, reset: nil, dormant: true),
            candidate("paused", status: .paused, processRunning: false, dormant: true),
            candidate("idle", processRunning: false, interrupted: false, dormant: true),
        ]
        let plan = LimitResumePlanner.evaluate(sessions: rows, autoResume: true, now: resumeAt)

        #expect(plan == LimitResumePlan(due: [], scheduled: [:]))
    }
}
