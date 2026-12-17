import Foundation
import Testing
@testable import StellwerkCore

private let now = Date(timeIntervalSince1970: 1_796_461_200)

private func account(fiveHour: RateLimitWindow?, sevenDay: RateLimitWindow?) -> StatusLineSnapshot {
    StatusLineSnapshot(
        sessionID: "s", modelID: nil, modelDisplayName: nil, totalCostUSD: nil,
        totalInputTokens: nil, totalOutputTokens: nil, contextUsedPercentage: nil,
        fiveHour: fiveHour, sevenDay: sevenDay
    )
}

@Suite struct LimitTimingTests {
    @Test func statusResetWinsOverAccount() {
        let statusReset = now.addingTimeInterval(600)
        let snapshot = account(
            fiveHour: RateLimitWindow(usedPercentage: 100, resetsAt: now.addingTimeInterval(3_600)),
            sevenDay: nil
        )

        #expect(LimitTiming.reset(for: .limit(resetsAt: statusReset), account: snapshot, now: now) == statusReset)
    }

    @Test func statusResetIsUsedEvenWhenItLiesInThePast() {
        let past = now.addingTimeInterval(-30)

        #expect(LimitTiming.reset(for: .limit(resetsAt: past), account: nil, now: now) == past)
    }

    @Test func nilStatusResetFallsBackToLatestExhaustedWindow() {
        let fiveHourReset = now.addingTimeInterval(3_600)
        let sevenDayReset = now.addingTimeInterval(86_400)
        let snapshot = account(
            fiveHour: RateLimitWindow(usedPercentage: 100, resetsAt: fiveHourReset),
            sevenDay: RateLimitWindow(usedPercentage: 104, resetsAt: sevenDayReset)
        )

        #expect(LimitTiming.reset(for: .limit(resetsAt: nil), account: snapshot, now: now) == sevenDayReset)
    }

    @Test func windowBelowHundredPercentIsIgnored() {
        let fiveHourReset = now.addingTimeInterval(3_600)
        let snapshot = account(
            fiveHour: RateLimitWindow(usedPercentage: 100, resetsAt: fiveHourReset),
            sevenDay: RateLimitWindow(usedPercentage: 99.9, resetsAt: now.addingTimeInterval(86_400))
        )

        #expect(LimitTiming.reset(for: .limit(resetsAt: nil), account: snapshot, now: now) == fiveHourReset)
    }

    @Test func resetAtOrBeforeNowIsIgnored() {
        let snapshot = account(
            fiveHour: RateLimitWindow(usedPercentage: 100, resetsAt: now),
            sevenDay: RateLimitWindow(usedPercentage: 100, resetsAt: now.addingTimeInterval(-1))
        )

        #expect(LimitTiming.reset(for: .limit(resetsAt: nil), account: snapshot, now: now) == nil)
    }

    @Test func nothingKnownGivesNil() {
        #expect(LimitTiming.reset(for: .limit(resetsAt: nil), account: nil, now: now) == nil)
        #expect(LimitTiming.reset(for: .limit(resetsAt: nil), account: account(fiveHour: nil, sevenDay: nil), now: now) == nil)
    }

    @Test(arguments: [
        SessionStatus.running, .done, .paused, .waiting(.question), .error(.exited(1)),
    ])
    func nonLimitStatusGivesNilEvenWithAnExhaustedAccount(status: SessionStatus) {
        let snapshot = account(
            fiveHour: RateLimitWindow(usedPercentage: 100, resetsAt: now.addingTimeInterval(3_600)),
            sevenDay: nil
        )

        #expect(LimitTiming.reset(for: status, account: snapshot, now: now) == nil)
    }
}
