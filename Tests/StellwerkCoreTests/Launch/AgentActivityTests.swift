import Foundation
import Testing
@testable import StellwerkCore

// Entry fields as listed by `claude agents --json` (docs/m0-spike.md), paths and ids anonymized.
private let agents = """
[{"pid":41001,"cwd":"/Users/example/demo","kind":"interactive","startedAt":1764930000000,"sessionId":"00000001-0000-4000-8000-000000000001","name":"demo","status":"busy"},
 {"pid":41002,"cwd":"/Users/example/other","kind":"interactive","startedAt":1764930100000,"sessionId":"00000002-0000-4000-8000-000000000002","name":"other","status":"waiting"},
 {"pid":41003,"cwd":"/Users/example/third","kind":"interactive","startedAt":1764930200000,"sessionId":"00000003-0000-4000-8000-000000000003","name":"third","status":"idle"},
 {"pid":41004,"cwd":"/Users/example/fourth","kind":"interactive","startedAt":1764930300000,"sessionId":"00000004-0000-4000-8000-000000000004","name":"fourth","status":"compacting"},
 {"cwd":"/Users/example/broken","status":"busy"}]
"""

private struct RecordingRunner: CommandRunning, @unchecked Sendable {
    let result: CommandResult?
    let calls = Calls()

    final class Calls: @unchecked Sendable {
        var value: [(String, [String], [String: String])] = []
    }

    func run(executable: String, arguments: [String], environment: [String: String], timeout: Duration) -> CommandResult? {
        calls.value.append((executable, arguments, environment))
        return result
    }
}

@Suite struct AgentActivityTests {
    private let data = Data(agents.utf8)

    @Test func parsesEntriesAndSkipsThoseWithoutPid() throws {
        let entries = try #require(AgentActivity.parse(data))
        #expect(entries == [
            AgentEntry(pid: 41001, sessionID: "00000001-0000-4000-8000-000000000001", status: .busy),
            AgentEntry(pid: 41002, sessionID: "00000002-0000-4000-8000-000000000002", status: .waiting),
            AgentEntry(pid: 41003, sessionID: "00000003-0000-4000-8000-000000000003", status: .idle),
            AgentEntry(pid: 41004, sessionID: "00000004-0000-4000-8000-000000000004", status: nil),
        ])
    }

    @Test func statusForAKnownPid() {
        #expect(AgentActivity.status(forPID: 41001, in: data) == .busy)
        #expect(AgentActivity.status(forPID: 41002, in: data) == .waiting)
        #expect(AgentActivity.status(forPID: 41003, in: data) == .idle)
    }

    @Test func unknownPidGivesNil() {
        #expect(AgentActivity.status(forPID: 99999, in: data) == nil)
    }

    @Test func unknownStatusStringGivesNil() {
        #expect(AgentActivity.status(forPID: 41004, in: data) == nil)
    }

    @Test func invalidJSONGivesNil() {
        #expect(AgentActivity.parse(Data("{not json".utf8)) == nil)
        #expect(AgentActivity.parse(Data(#"{"pid":1}"#.utf8)) == nil)
        #expect(AgentActivity.status(forPID: 41001, in: Data("{not json".utf8)) == nil)
    }
}

@Suite struct AgentActivityMapTests {
    private let data = Data(agents.utf8)

    @Test func mapHoldsEveryPidWithAKnownStatus() {
        #expect(AgentActivity.statuses(in: data) == [41001: .busy, 41002: .waiting, 41003: .idle])
    }

    @Test func firstEntryOfADuplicatePidWins() {
        let duplicate = #"[{"pid":7,"status":"busy"},{"pid":7,"status":"idle"},{"pid":8,"status":"sleeping"},{"pid":8,"status":"idle"}]"#
        #expect(AgentActivity.statuses(in: Data(duplicate.utf8)) == [7: .busy, 8: .idle])
    }

    @Test func emptyArrayGivesAnEmptyMap() {
        #expect(AgentActivity.statuses(in: Data("[]".utf8)) == [:])
    }

    @Test func nonArrayGivesNil() {
        #expect(AgentActivity.statuses(in: Data(#"{"pid":41001,"status":"busy"}"#.utf8)) == nil)
        #expect(AgentActivity.statuses(in: Data("{not json".utf8)) == nil)
    }

    @Test func probeAllRunsOneCallWithTheLaunchEnvironment() {
        let runner = RecordingRunner(result: CommandResult(exitStatus: 0, stdout: data))
        let environment = ["PATH": "/opt/bin"]
        let statuses = AgentActivity.probeAll(claudePath: "/opt/bin/claude", environment: environment, runner: runner)
        #expect(statuses == [41001: .busy, 41002: .waiting, 41003: .idle])
        #expect(runner.calls.value.count == 1)
        #expect(runner.calls.value.map { $0.1 } == [["agents", "--json"]])
        #expect(runner.calls.value.map { $0.2 } == [environment])
    }

    @Test func probeAllFailureGivesNil() {
        #expect(AgentActivity.probeAll(claudePath: "/c", environment: [:], runner: RecordingRunner(result: nil)) == nil)
        let failed = RecordingRunner(result: CommandResult(exitStatus: 1, stdout: data))
        #expect(AgentActivity.probeAll(claudePath: "/c", environment: [:], runner: failed) == nil)
    }

    @Test func probeAllAsyncAgainstARealExecutable() async {
        let folder = TempFolder()
        let script = "#!/bin/sh\n[ \"$1 $2\" = \"agents --json\" ] || exit 9\ncat <<'EOF'\n\(agents)\nEOF\n"
        let claude = folder.write("claude", script, mode: 0o755)
        let statuses = await AgentActivity.probeAllAsync(claudePath: claude, environment: [:])
        #expect(statuses == [41001: .busy, 41002: .waiting, 41003: .idle])
    }
}
