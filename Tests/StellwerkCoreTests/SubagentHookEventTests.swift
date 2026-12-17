import Foundation
import Testing
@testable import StellwerkCore

private func decode(_ json: String) throws -> HookEvent {
    try HookEvent.decode(Data(json.utf8))
}

private let probeSession = "1ba30e8d-2fe8-471f-ad11-6594c1ce6396"
private let subagent = "a6445490118c0b50a"
private let sleepTask = BackgroundTask(id: subagent, kind: .subagent, status: "running", agentType: "general-purpose")

@Suite struct SubagentHookEventTests {
    @Test func subagentStartCarriesAgentIDAndType() throws {
        let event = try decode(recordedSubagentStart)
        #expect(event.kind == .subagentStart)
        #expect(event.sessionID == probeSession)
        #expect(event.agentID == subagent)
        #expect(event.agentType == "general-purpose")
        #expect(event.backgroundTasks == nil)
    }

    @Test func internalSubagentStopHasAnEmptyTypeAndListsTheRunningSubagent() throws {
        let event = try decode(recordedSubagentStopInternal)
        #expect(event.kind == .subagentStop)
        #expect(event.agentID == "a655479dc09df01b7")
        #expect(event.agentType == "")
        #expect(event.backgroundTasks == [sleepTask])
    }

    @Test func subagentStopListsEveryTaskKind() throws {
        let event = try decode(recordedSubagentStopWaiting)
        #expect(event.agentID == subagent)
        #expect(event.backgroundTasks == [
            sleepTask,
            BackgroundTask(id: "bwc2oywbg", kind: .shell, status: "running"),
            BackgroundTask(id: "b4uj7rruf", kind: .monitor, status: "running"),
        ])
    }

    @Test func toolHookInsideASubagentCarriesItsAgentID() throws {
        let event = try decode(recordedSubagentPreToolUseBash)
        #expect(event.kind == .preToolUse(tool: "Bash"))
        #expect(event.toolUseID == "toolu_012FnSu5TFkd11AvxvF7XCr9")
        #expect(event.agentID == subagent)
        #expect(event.agentType == "general-purpose")
    }

    @Test func stopCarriesTheRunningSubagentAndLaterAnEmptyList() throws {
        let running = try decode(recordedStopWithSubagent)
        #expect(running.kind == .stop(lastAssistantMessage: "started"))
        #expect(running.agentID == nil)
        #expect(running.backgroundTasks == [sleepTask])

        let finished = try decode(recordedStopAfterSubagent)
        #expect(finished.backgroundTasks == [])
    }

    @Test func mainHookHasNoAgent() throws {
        let event = try decode(recordedPreToolUseBash)
        #expect(event.agentID == nil)
        #expect(event.agentType == nil)
    }

    @Test func backgroundTasksAreReadOnlyOnStopAndSubagentStop() throws {
        let event = try decode("""
        {"session_id":"s","hook_event_name":"UserPromptSubmit","background_tasks":[{"id":"x","type":"subagent","status":"running"}]}
        """)
        #expect(event.kind == .userPromptSubmit)
        #expect(event.backgroundTasks == nil)
    }

    @Test func brokenTaskEntriesAreDroppedAndAWrongTypeReadsAsNoList() throws {
        let event = try decode("""
        {"session_id":"s","hook_event_name":"Stop","background_tasks":[{"id":"a","type":"subagent","status":"running"},
         {"type":"shell","status":"running"},{"id":"","type":"shell","status":"running"},{"id":"c","status":"running"},
         {"id":"d","type":"cron","status":"done","agent_type":7},"text"]}
        """)
        #expect(event.backgroundTasks == [
            BackgroundTask(id: "a", kind: .subagent, status: "running"),
            BackgroundTask(id: "d", kind: .other("cron"), status: "done"),
        ])

        let wrong = try decode(#"{"session_id":"s","hook_event_name":"Stop","background_tasks":"none"}"#)
        #expect(wrong.kind == .stop(lastAssistantMessage: nil))
        #expect(wrong.backgroundTasks == nil)
    }

    @Test func emptyAgentIDReadsAsNone() throws {
        let event = try decode(#"{"session_id":"s","hook_event_name":"PostToolUse","tool_name":"Bash","agent_id":""}"#)
        #expect(event.agentID == nil)
    }

    @Test func subagentEventsAreSubscribedWithAMatcher() {
        #expect(SubscribedHookEvents.names.suffix(2) == ["SubagentStart", "SubagentStop"])
        #expect(SubscribedHookEvents.withMatcher.isSuperset(of: ["SubagentStart", "SubagentStop"]))
    }

    @Test func envelopeKeepsAgentFieldsAndReducesBackgroundTasks() throws {
        let data = try #require(HookEnvelope.make(from: Data(recordedSubagentStopWaiting.utf8)))
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["agent_id"] as? String == subagent)
        #expect(object["agent_type"] as? String == "general-purpose")
        let tasks = try #require(object["background_tasks"] as? [[String: String]])
        #expect(tasks == [
            ["id": subagent, "type": "subagent", "status": "running", "agent_type": "general-purpose"],
            ["id": "bwc2oywbg", "type": "shell", "status": "running"],
            ["id": "b4uj7rruf", "type": "monitor", "status": "running"],
        ])

        let event = try HookEvent.decode(data)
        #expect(event == (try decode(recordedSubagentStopWaiting)))
    }

    @Test func envelopeKeepsAnEmptyTaskList() throws {
        let data = try #require(HookEnvelope.make(from: Data(recordedStopAfterSubagent.utf8)))
        #expect(try HookEvent.decode(data).backgroundTasks == [])
    }
}
