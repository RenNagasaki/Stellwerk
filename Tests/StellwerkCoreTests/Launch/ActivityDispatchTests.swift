import Testing
@testable import StellwerkCore

@Suite struct ActivityDispatchTests {
    @Test func matchesSessionsByPidAndSkipsUnknownAndMissingPids() {
        let statuses: [Int32: AgentStatus] = [41001: .busy, 41003: .idle, 50000: .waiting]
        let sessions: [(token: String, pid: Int32?)] = [
            (token: "token-a", pid: 41001),
            (token: "token-b", pid: 41002),
            (token: "token-c", pid: nil),
            (token: "token-d", pid: 41003),
        ]
        #expect(ActivityDispatch.messages(statuses: statuses, sessions: sessions) == [
            RoutedMessage(token: "token-a", input: .activity(.busy)),
            RoutedMessage(token: "token-d", input: .activity(.idle)),
        ])
    }

    @Test func emptyProbeResultGivesNoMessages() {
        #expect(ActivityDispatch.messages(statuses: [:], sessions: [(token: "token-a", pid: 41001)]).isEmpty)
    }

    @Test func noSessionsGiveNoMessages() {
        #expect(ActivityDispatch.messages(statuses: [41001: .busy], sessions: []).isEmpty)
    }
}
