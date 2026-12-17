import Foundation
@testable import Stellwerk
import StellwerkCore
import Testing

extension AppHarness {
    /// A live session whose turn the limit cut short; its window resets `resetIn` seconds from now.
    func interruptedByLimit(_ folder: String, resetIn: TimeInterval) async throws -> (String, Date) {
        let (token, _) = try await startPrompted(folder)
        route(token, .userPromptSubmit)
        route(token, .stopFailure(.rateLimit, details: nil, lastAssistantMessage: nil))
        let reset = clock.now.addingTimeInterval(resetIn)
        try routeLimits(token, used: 100, resetsAt: reset)
        #expect(model.session(token)?.status == .limit(resetsAt: reset))
        #expect(model.canContinueNow(token))
        return (token, reset)
    }

    /// "Resume automatically after the limit" is off by default.
    func enableAutoResume() {
        var settings = model.workspace.state.settings
        settings.notifications.autoResume = true
        model.saveSettings(settings)
    }
}

@Suite("Limit display, Continue now and auto resume")
@MainActor
struct LimitTests {
    private var continueArguments: [String] {
        ["--", L10n.string("resume.continuePrompt")]
    }

    @Test("auto resume relaunches 60 s after the reset with the continue prompt, not before, selection unchanged")
    func autoResume() async throws {
        try await withHarness(live: true) { h in
            h.enableAutoResume()
            let (a, reset) = try await h.interruptedByLimit("a", resetIn: 3600)
            let (b, _) = try await h.startPrompted("b")
            h.model.setArrangement(.sideBySide)
            h.model.select(b)
            let panes = h.model.splitTokens
            let summary = h.model.summary(of: try #require(h.model.session(a)))
            #expect(summary.limitReset == reset)
            #expect(summary.autoResumeAt == reset.addingTimeInterval(LimitResumePlanner.grace))
            #expect(StatusPresentation.limitLabel(summary, now: h.clock.now) == .resumes(reset.addingTimeInterval(60)))
            #expect(h.model.limitNotice(of: a) == LimitNotice(
                reset: reset, resumeAt: reset.addingTimeInterval(60), canContinueNow: true, autoResume: .on
            ))
            try await waitUntil("limit tick") { h.attentionSleeper.waiting == 1 }
            #expect(h.attentionSleeper.requests == [AttentionCenter.tickInterval])

            h.clock.advance(by: 3659)
            h.attentionSleeper.fire()
            try await waitUntil("second tick") { h.attentionSleeper.requests.count == 2 }
            #expect(try h.starts(in: "a").count == 1)
            #expect(h.model.isLive(a))

            h.clock.advance(by: 1)
            h.attentionSleeper.fire()
            try await h.waitStarts("a", count: 2)
            #expect(try h.starts(in: "a").last == ["--resume", a] + h.settingsArgument(a) + continueArguments)
            #expect(h.model.selectedToken == b)
            #expect(h.model.splitTokens == panes)
            #expect(h.model.workspace.state.arrangement == .sideBySide)

            try await waitUntil("resumed turn done") {
                h.model.session(a)?.tracker?.promptedSessionIDs == [a] && h.model.session(a)?.status == .done
            }
            #expect(!h.model.attention.isTicking)
            #expect(h.model.attention.lastAutoResumeReset == [a: reset])
        }
    }

    @Test("Continue now relaunches an interrupted session at once and shows it")
    func continueNow() async throws {
        try await withHarness(live: true) { h in
            h.enableAutoResume()
            let (a, _) = try await h.interruptedByLimit("a", resetIn: 3600)
            let (b, _) = try await h.startPrompted("b")
            h.model.select(b)
            h.model.continueNow(a)
            try await h.waitStarts("a", count: 2)
            #expect(try h.starts(in: "a").last == ["--resume", a] + h.settingsArgument(a) + continueArguments)
            #expect(h.model.selectedToken == a)
        }
    }

    @Test("an idle session the account window turns into limit only shows the limit, without Continue now")
    func idleSessionFlippedToLimit() async throws {
        try await withHarness(live: true) { h in
            h.enableAutoResume()
            let (a, _) = try await h.startPrompted("a")
            let reset = h.clock.now.addingTimeInterval(3600)
            try h.routeLimits(a, used: 100, resetsAt: reset)
            #expect(h.model.session(a)?.status == .limit(resetsAt: reset))
            #expect(!h.model.canContinueNow(a))
            #expect(h.model.limitNotice(of: a) == LimitNotice(
                reset: reset, resumeAt: nil, canContinueNow: false, autoResume: nil
            ))
            h.model.continueNow(a)
            h.clock.advance(by: 3700)
            h.model.attention.evaluate()
            #expect(try h.starts(in: "a").count == 1)
        }
    }

    @Test("Don't resume automatically opts the session out; Resume automatically turns it back on")
    func optOut() async throws {
        try await withHarness(live: true) { h in
            h.enableAutoResume()
            let (a, reset) = try await h.interruptedByLimit("a", resetIn: 600)
            h.model.setAutoResume(a, enabled: false)
            #expect(h.model.limitNotice(of: a)?.autoResume == .optedOut)
            #expect(h.model.summary(of: try #require(h.model.session(a))).autoResumeAt == nil)

            h.clock.advance(by: 700)
            h.model.attention.evaluate()
            #expect(try h.starts(in: "a").count == 1)
            #expect(h.model.isLive(a))

            h.model.setAutoResume(a, enabled: true)
            try await h.waitStarts("a", count: 2)
            #expect(h.model.attention.lastAutoResumeReset == [a: reset])
        }
    }

    @Test("with the setting off (the default) nothing resumes on its own")
    func settingOff() async throws {
        try await withHarness(live: true) { h in
            #expect(!h.model.workspace.state.settings.notifications.autoResume)
            let (a, _) = try await h.interruptedByLimit("a", resetIn: 600)
            #expect(h.model.summary(of: try #require(h.model.session(a))).autoResumeAt == nil)
            #expect(h.model.limitNotice(of: a)?.autoResume == nil)
            h.clock.advance(by: 700)
            h.model.attention.evaluate()
            #expect(try h.starts(in: "a").count == 1)
        }
    }

    @Test("limit texts in Europe/Berlin: resets from the status or the newest account snapshot, plain without one")
    func limitTexts() async throws {
        try await withHarness { h in
            let a = try await h.newSession("a")
            let b = try await h.newSession("b")
            let reset = h.clock.now.addingTimeInterval(3600)
            h.route(b, .stopFailure(.rateLimit, details: nil, lastAssistantMessage: nil))
            #expect(StatusPresentation.limitLabel(h.model.summaries[1], now: h.clock.now) == .plain)
            #expect(h.model.limitNotice(of: b) == LimitNotice(reset: nil, resumeAt: nil, canContinueNow: false, autoResume: nil))

            h.route(a, .stopFailure(.rateLimit, details: nil, lastAssistantMessage: nil))
            try h.routeLimits(a, used: 100, resetsAt: reset)
            let summaries = h.model.summaries
            #expect(summaries[0].status == .limit(resetsAt: reset))
            #expect(StatusPresentation.limitLabel(summaries[0], now: h.clock.now) == .resets(reset))
            #expect(summaries[1].status == .limit(resetsAt: nil))
            #expect(StatusPresentation.limitLabel(summaries[1], now: h.clock.now) == .resets(reset))
            #expect(summaries.map(\.autoResumeAt) == [nil, nil])
            #expect(StatusPresentation.time(reset, now: h.clock.now, timeZone: h.model.zone) == "10:00")
            #expect(StatusPresentation.time(reset.addingTimeInterval(60), now: h.clock.now, timeZone: h.model.zone) == "10:01")

            h.clock.advance(by: 3601)
            #expect(StatusPresentation.limitLabel(h.model.summaries[0], now: h.clock.now) == .plain)
            #expect(h.model.limitNotice(of: a)?.reset == nil)
        }
    }
}
