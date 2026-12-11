import Foundation
import Testing
@testable import StellwerkCore

// Payloads recorded from Claude Code 2.1.337 (docs/m0-spike.md, "Recorded payloads (M1)").
private let postToolUse = """
{"session_id":"00000001-0000-4000-8000-000000000001","cwd":"/Users/example/demo","permission_mode":"auto","effort":{"level":"medium"},"hook_event_name":"PostToolUse","tool_name":"Bash","tool_input":{"command":"mkdir -p out && touch out/marker.txt","description":"Create out directory and marker.txt file"},"tool_response":{"stdout":"","stderr":"","interrupted":false},"tool_use_id":"toolu_00000002","duration_ms":180}
"""
private let postToolUseFailure = """
{"session_id":"00000001-0000-4000-8000-000000000001","cwd":"/Users/example/demo","permission_mode":"auto","effort":{"level":"medium"},"hook_event_name":"PostToolUseFailure","tool_name":"Read","tool_input":{"file_path":"/Users/example/demo/does-not-exist.txt"},"tool_use_id":"toolu_00000003","error":"File does not exist. Note: your current working directory is /Users/example/demo.","is_interrupt":false,"duration_ms":6}
"""
private let preCompact = """
{"session_id":"00000004-0000-4000-8000-000000000004","cwd":"/Users/example/demo","hook_event_name":"PreCompact","trigger":"manual","custom_instructions":null}
"""
private let postCompact = """
{"session_id":"00000004-0000-4000-8000-000000000004","cwd":"/Users/example/demo","hook_event_name":"PostCompact","trigger":"manual","compact_summary":"<analysis>\\nThe conversation is short. The user cleared the s..."}
"""
private let sessionStartCompact = """
{"session_id":"00000004-0000-4000-8000-000000000004","cwd":"/Users/example/demo","hook_event_name":"SessionStart","source":"compact","model":"claude-haiku-5-5"}
"""
private let permissionRequest = """
{"session_id":"00000001-0000-4000-8000-000000000001","cwd":"/Users/example/demo","permission_mode":"default","effort":{"level":"medium"},"hook_event_name":"PermissionRequest","tool_name":"Bash","tool_input":{"command":"mkdir -p out && touch out/marker.txt"},"permission_suggestions":[{"type":"addRules","rules":[{"toolName":"Bash","ruleContent":"mkdir -p out"}]}]}
"""
private let stopFailure = """
{"session_id":"00000001-0000-4000-8000-000000000001","hook_event_name":"StopFailure","error":"rate_limit","error_details":"429 Too Many Requests"}
"""
private let notification = """
{"session_id":"00000001-0000-4000-8000-000000000001","hook_event_name":"Notification","message":"Claude needs your permission","notification_type":"permission_prompt"}
"""

private func envelopeObject(_ payload: String) throws -> [String: Any] {
    let data = try #require(HookEnvelope.make(from: Data(payload.utf8)))
    return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
}

@Suite struct HookEnvelopeTests {
    @Test func keepsOnlyKnownFields() throws {
        let object = try envelopeObject(postToolUseFailure)
        #expect(Set(object.keys) == [
            "session_id", "cwd", "permission_mode", "hook_event_name", "tool_name", "tool_use_id", "error",
            "is_interrupt", "duration_ms", "tool_summary",
        ])
        #expect(object["tool_summary"] as? String == "/Users/example/demo/does-not-exist.txt")
        #expect(object["tool_use_id"] as? String == "toolu_00000003")
        #expect(object["is_interrupt"] as? Bool == false)
        #expect(object["duration_ms"] as? Int == 6)
    }

    @Test func keepsCompactFieldsAndDropsNull() throws {
        let pre = try envelopeObject(preCompact)
        #expect(pre["trigger"] as? String == "manual")
        #expect(pre["custom_instructions"] == nil)
        let post = try envelopeObject(postCompact)
        #expect(post["compact_summary"] as? String == "<analysis>\nThe conversation is short. The user cleared the s...")
    }

    @Test func truncatesLongStringsTo4KiB() throws {
        let message = String(repeating: "x", count: 10 * 1024)
        let payload = #"{"session_id":"s","hook_event_name":"Notification","notification_type":"idle_prompt","message":"\#(message)"}"#
        let object = try envelopeObject(payload)
        #expect(object["message"] as? String == String(repeating: "x", count: 4096))
    }

    @Test func truncationKeepsWholeCharacters() {
        let text = "a" + String(repeating: "\u{00E9}", count: 3000)
        let truncated = HookEnvelope.truncate(text)
        #expect(truncated == "a" + String(repeating: "\u{00E9}", count: 2047))
        #expect(truncated.utf8.count == 4095)
    }

    @Test(arguments: [
        postToolUse, postToolUseFailure, preCompact, postCompact, sessionStartCompact, stopFailure, notification,
    ])
    func decodesToTheSameEventAsTheRawPayload(payload: String) throws {
        let envelope = try #require(HookEnvelope.make(from: Data(payload.utf8)))
        #expect(try HookEvent.decode(envelope) == HookEvent.decode(Data(payload.utf8)))
    }

    @Test(arguments: [
        (recordedM2PreToolUseBash, "touch marker.txt"),
        (recordedM2PermissionRequestBash, "touch marker.txt"),
        (recordedM2PreToolUseAskUserQuestion, "Möchtest du lieber Tee oder Kaffee?"),
    ])
    func addsToolSummaryAndDropsToolInput(payload: String, summary: String) throws {
        let object = try envelopeObject(payload)
        #expect(object["tool_summary"] as? String == summary)
        #expect(object["tool_input"] == nil)
        #expect(object["permission_suggestions"] == nil)
    }

    @Test func permissionRequestDecodesLikeTheRawPayloadPlusSummary() throws {
        let envelope = try #require(HookEnvelope.make(from: Data(permissionRequest.utf8)))
        let raw = try HookEvent.decode(Data(permissionRequest.utf8))
        #expect(try HookEvent.decode(envelope) == HookEvent(
            sessionID: raw.sessionID, cwd: raw.cwd, permissionMode: raw.permissionMode,
            kind: .permissionRequest(tool: "Bash", summary: "mkdir -p out && touch out/marker.txt")
        ))
    }

    @Test func toolWithoutSummaryFieldGetsNoSummary() throws {
        let payload = #"{"session_id":"s","hook_event_name":"PreToolUse","tool_name":"TodoWrite","tool_input":{"todos":[]}}"#
        #expect(try envelopeObject(payload)["tool_summary"] == nil)
        let noInput = #"{"session_id":"s","hook_event_name":"PreToolUse","tool_name":"Bash"}"#
        #expect(try envelopeObject(noInput)["tool_summary"] == nil)
    }

    @Test func payloadToolSummaryFieldIsNotForwarded() throws {
        let payload = #"{"session_id":"s","hook_event_name":"PreToolUse","tool_name":"TodoWrite","tool_summary":"forged"}"#
        #expect(try envelopeObject(payload)["tool_summary"] == nil)
    }

    @Test func nonObjectPayloadGivesNoEnvelope() {
        #expect(HookEnvelope.make(from: Data("[1,2]".utf8)) == nil)
        #expect(HookEnvelope.make(from: Data("not json".utf8)) == nil)
        #expect(HookEnvelope.make(from: Data()) == nil)
    }
}
