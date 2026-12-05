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
        #expect(router[tokenB]?.status == .done)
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
        router.processExited(token: tokenA, .exited(143))
        #expect(router[tokenA]?.status == .paused)
    }
}
