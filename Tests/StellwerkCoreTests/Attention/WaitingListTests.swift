import Foundation
import Testing
@testable import StellwerkCore

private let base = Date(timeIntervalSince1970: 1_796_461_200)

private func summary(_ token: String, _ status: SessionStatus, group: GroupID? = nil) -> SessionSummary {
    SessionSummary(
        token: token,
        name: token,
        projectPath: "/work/\(token)",
        groupID: group,
        status: status,
        isLive: true,
        statusSince: base
    )
}

private func stamped(_ summaries: [SessionSummary], _ since: [String: Date]) -> [SessionSummary] {
    summaries.map { summary in
        var copy = summary
        copy.waitingSince = since[summary.token]
        return copy
    }
}

@Suite struct WaitingListTests {
    @Test func oldestWaitComesFirstAcrossGroups() {
        let summaries = [
            summary("a", .waiting(.question), group: GroupID()),
            summary("b", .waiting(.permission(tool: "Bash")), group: GroupID()),
            summary("c", .waiting(.elicitation)),
        ]
        let since = ["a": base.addingTimeInterval(300), "b": base.addingTimeInterval(100), "c": base.addingTimeInterval(200)]

        let entries = WaitingList.entries(stamped(summaries, since))

        #expect(entries.map(\.token) == ["b", "c", "a"])
    }

    @Test func reasonChangeKeepsTheWaitStartAndSoThePosition() {
        let before = [summary("a", .waiting(.question)), summary("b", .waiting(.question))]
        let after = [summary("a", .waiting(.permission(tool: "Edit"))), summary("b", .waiting(.question))]
        let since = ["a": base.addingTimeInterval(10), "b": base.addingTimeInterval(20)]

        #expect(WaitingList.entries(stamped(before, since)).map(\.token) == ["a", "b"])
        #expect(WaitingList.entries(stamped(after, since)).map(\.token) == ["a", "b"])
    }

    @Test func nonWaitingSessionsAreLeftOut() {
        let summaries = [
            summary("run", .running),
            summary("wait", .waiting(.question)),
            summary("done", .done),
            summary("paused", .paused),
            summary("err", .error(.exited(1))),
            summary("limit", .limit(resetsAt: nil)),
        ]

        let entries = WaitingList.entries(stamped(summaries, Dictionary(uniqueKeysWithValues: summaries.map { ($0.token, base) })))

        #expect(entries.map(\.token) == ["wait"])
    }

    @Test func tiesKeepInputOrderAndUnknownStartGoesLast() {
        let summaries = [
            summary("unknown1", .waiting(.question)),
            summary("tie1", .waiting(.question)),
            summary("unknown2", .waiting(.question)),
            summary("tie2", .waiting(.question)),
            summary("early", .waiting(.question)),
        ]
        let since = ["tie1": base.addingTimeInterval(50), "tie2": base.addingTimeInterval(50), "early": base]

        let entries = WaitingList.entries(stamped(summaries, since))

        #expect(entries.map(\.token) == ["early", "tie1", "tie2", "unknown1", "unknown2"])
    }

    @Test func emptyInputGivesEmptyList() {
        #expect(WaitingList.entries([]) == [])
    }
}

