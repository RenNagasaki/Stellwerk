import Foundation
import Testing
@testable import StellwerkCore

private let tokenA = "0000000a-0000-4000-8000-00000000000a"
private let tokenB = "0000000b-0000-4000-8000-00000000000b"
private let now = Date(timeIntervalSince1970: 1_800_000_000)

private func message(_ token: String, _ kind: HookEvent.Kind, stamp: UInt64 = 1) -> RoutedMessage {
    RoutedMessage(token: token, input: .hook(HookEvent(sessionID: token, cwd: nil, permissionMode: nil, kind: kind),
                                             Stamp(nanoseconds: stamp)))
}

@Suite struct SessionRouterTests {
    @Test func knownTokenReachesItsTracker() {
        var router = SessionRouter()
        router.register(token: tokenA)
        let routed = router.route(message(tokenA, .userPromptSubmit), now: now)
        #expect(routed)
        #expect(router[tokenA]?.status == .running)
    }

    @Test func unknownTokenIsDropped() {
        var router = SessionRouter()
        router.register(token: tokenA)
        let routed = router.route(message(tokenB, .userPromptSubmit), now: now)
        #expect(!routed)
        #expect(router[tokenB] == nil)
        #expect(router[tokenA]?.status == .done)
    }

    @Test func twoTokensAreTrackedApart() {
        var router = SessionRouter()
        router.register(token: tokenA)
        router.register(token: tokenB)
        router.route(message(tokenA, .userPromptSubmit), now: now)
        router.route(message(tokenB, .stopFailure(.rateLimit, details: nil)), now: now)
        router.processExited(token: tokenB, .exited(0))
        #expect(router[tokenA]?.status == .running)
        #expect(router[tokenA]?.processRunning == true)
        #expect(router[tokenB]?.status == .ended)
        #expect(router[tokenB]?.processRunning == false)
    }

    @Test func removedTokenIsDropped() {
        var router = SessionRouter()
        router.register(token: tokenA)
        router.remove(token: tokenA)
        let routed = router.route(message(tokenA, .userPromptSubmit), now: now)
        #expect(!routed)
    }

    @Test func registeringAgainKeepsTheTracker() {
        var router = SessionRouter()
        router.register(token: tokenA)
        router.route(message(tokenA, .userPromptSubmit), now: now)
        router.register(token: tokenA)
        #expect(router[tokenA]?.status == .running)
    }

    @Test func pauseIsForwarded() {
        var router = SessionRouter()
        router.register(token: tokenA)
        router.requestPause(token: tokenA)
        #expect(router[tokenA]?.pausePending == true)
        router.pauseTerminationSent(token: tokenA)
        router.processExited(token: tokenA, .exited(143))
        #expect(router[tokenA]?.status == .paused)
        #expect(router[tokenA]?.endedBy == .pause)
    }

    @Test func registerWithAResumedIDStartsFromThatID() {
        var router = SessionRouter()
        router.register(token: tokenB, resumedSessionID: tokenA, now: now)
        #expect(router[tokenB]?.currentSessionID == tokenA)
        #expect(router[tokenB]?.statusSince == now)
        #expect(router[tokenA] == nil)
    }

    @Test func messageOfTheEndedLaunchIsDroppedAfterTheSwitch() {
        var router = SessionRouter()
        router.register(token: tokenA, now: now)
        router.requestRelaunch(token: tokenA)
        router.processExited(token: tokenA, .exited(143), now: now)
        #expect(router[tokenA]?.endedBy == .relaunch)
        router.remove(token: tokenA)
        router.register(token: tokenB, resumedSessionID: tokenA, now: now)
        let routed = router.route(message(tokenA, .userPromptSubmit), now: now)
        #expect(!routed)
        #expect(router[tokenB]?.status == .done)
    }

    @Test func cancelPauseIsForwarded() {
        var router = SessionRouter()
        router.register(token: tokenA, now: now)
        router.requestPause(token: tokenA)
        router.cancelPause(token: tokenA)
        #expect(router[tokenA]?.pausePending == false)
    }
}

private let tokenC = "0000000c-0000-4000-8000-00000000000c"

private func snapshotMessage(_ token: String, cost: Double, stamp: UInt64) -> RoutedMessage {
    let snapshot = StatusLineSnapshot(sessionID: token, modelID: nil, modelDisplayName: nil, totalCostUSD: cost,
                                      totalInputTokens: nil, totalOutputTokens: nil, contextUsedPercentage: nil,
                                      fiveHour: nil, sevenDay: nil)
    return RoutedMessage(token: token, input: .statusLine(snapshot, Stamp(nanoseconds: stamp)))
}

private func toolMessage(_ token: String, _ kind: HookEvent.Kind, id: String?, stamp: UInt64) -> RoutedMessage {
    RoutedMessage(token: token, input: .hook(HookEvent(sessionID: token, cwd: nil, permissionMode: nil, kind: kind,
                                                       toolUseID: id), Stamp(nanoseconds: stamp)))
}

@Suite struct SessionRouterManySessionsTests {
    @Test func threeSessionsWithInterleavedMessagesEndWithTheirOwnState() {
        var router = SessionRouter()
        for token in [tokenA, tokenB, tokenC] { router.register(token: token, now: now) }
        let later = now.addingTimeInterval(SessionStatusTracker.activityQuietPeriod)
        let messages: [(RoutedMessage, Date)] = [
            (message(tokenA, .userPromptSubmit, stamp: 1), now),
            (message(tokenB, .userPromptSubmit, stamp: 2), now),
            (toolMessage(tokenA, .preToolUse(tool: "Bash", summary: "make"), id: "toolu_a", stamp: 3), now),
            (snapshotMessage(tokenC, cost: 0.5, stamp: 4), now),
            (message(tokenC, .userPromptSubmit, stamp: 5), now),
            (toolMessage(tokenB, .preToolUse(tool: "Read", summary: "/Users/example/b"), id: "toolu_b", stamp: 6), now),
            (message(tokenB, .permissionRequest(tool: "Read", summary: "/Users/example/b"), stamp: 7), now),
            (snapshotMessage(tokenA, cost: 1.25, stamp: 8), now),
            (message(tokenC, .stop(lastAssistantMessage: "All set.\nMore."), stamp: 9), now),
            (RoutedMessage(token: tokenB, input: .activity(.idle)), later),
            (RoutedMessage(token: tokenA, input: .activity(.busy)), later),
        ]
        for (routed, time) in messages { router.route(routed, now: time) }

        #expect(router[tokenA]?.status == .running)
        #expect(router[tokenA]?.lastActivity == .tool(name: "Bash", summary: "make"))
        #expect(router[tokenA]?.latestSnapshot?.totalCostUSD == 1.25)
        #expect(router[tokenB]?.status == .done)
        #expect(router[tokenB]?.lastActivity == .tool(name: "Read", summary: "/Users/example/b"))
        #expect(router[tokenB]?.latestSnapshot == nil)
        #expect(router[tokenC]?.status == .done)
        #expect(router[tokenC]?.lastActivity == .answer("All set."))
        #expect(router[tokenC]?.latestSnapshot?.totalCostUSD == 0.5)
    }

    @Test func activityForARemovedTokenIsDropped() {
        var router = SessionRouter()
        router.register(token: tokenA, now: now)
        router.register(token: tokenB, now: now)
        router.remove(token: tokenB)
        let routed = router.route(RoutedMessage(token: tokenB, input: .activity(.busy)), now: now)
        #expect(!routed)
        #expect(router.trackers.keys.sorted() == [tokenA])
    }

    @Test func registerAndExitPassTheTime() {
        var router = SessionRouter()
        router.register(token: tokenA, now: now)
        #expect(router[tokenA]?.statusSince == now)
        let exit = now.addingTimeInterval(7)
        router.processExited(token: tokenA, .exited(1), now: exit)
        #expect(router[tokenA]?.statusSince == exit)
    }

    @Test func stopIsForwardedToItsSessionOnly() {
        var router = SessionRouter()
        router.register(token: tokenA, now: now)
        router.register(token: tokenB, now: now)
        router.requestStop(token: tokenA)
        router.processExited(token: tokenA, .exited(143), now: now)
        router.processExited(token: tokenB, .exited(143), now: now)
        #expect(router[tokenA]?.status == .ended)
        #expect(router[tokenB]?.status == .error(.exited(143)))
    }
}
