import Foundation
import Testing
@testable import StellwerkCore

// Payload shapes recorded from Claude Code 2.1.337 (M0 spike), paths anonymized.
private func decode(_ json: String) throws -> HookEvent {
    try HookEvent.decode(Data(json.utf8))
}

private let sid = "d1a31bad-da6b-4e0a-953e-027e516bff3f"

@Suite struct HookEventTests {
    @Test func sessionStartCarriesSourceAndCwd() throws {
        let event = try decode("""
        {"session_id":"\(sid)","transcript_path":"/Users/example/.claude/projects/x/\(sid).jsonl",
         "cwd":"/Users/example/claude-sessions/demo","hook_event_name":"SessionStart","source":"resume","model":"claude-haiku-5-5"}
        """)
        #expect(event == HookEvent(sessionID: sid, cwd: "/Users/example/claude-sessions/demo",
                                   permissionMode: nil, kind: .sessionStart(source: "resume")))
    }

    @Test func permissionRequestKeepsToolAndMode() throws {
        let event = try decode("""
        {"session_id":"\(sid)","cwd":"/tmp/x","permission_mode":"default","effort":{"level":"medium"},
         "hook_event_name":"PermissionRequest","tool_name":"Bash",
         "tool_input":{"command":"mkdir -p out && touch out/marker.txt"},
         "permission_suggestions":[{"type":"addRules","rules":[{"toolName":"Bash","ruleContent":"mkdir -p out"}]}]}
        """)
        #expect(event.kind == .permissionRequest(tool: "Bash"))
        #expect(event.permissionMode == "default")
    }

    @Test func permissionPromptNotification() throws {
        let event = try decode("""
        {"session_id":"\(sid)","hook_event_name":"Notification","message":"Claude needs your permission","notification_type":"permission_prompt"}
        """)
        #expect(event.kind == .notification(.permissionPrompt, message: "Claude needs your permission"))
    }

    @Test func idlePromptNotification() throws {
        let event = try decode("""
        {"session_id":"\(sid)","hook_event_name":"Notification","message":"Claude is waiting for your input","notification_type":"idle_prompt"}
        """)
        #expect(event.kind == .notification(.idlePrompt, message: "Claude is waiting for your input"))
    }

    @Test func unknownNotificationTypeIsKeptVerbatim() throws {
        let event = try decode("""
        {"session_id":"\(sid)","hook_event_name":"Notification","message":"m","notification_type":"agent_needs_input"}
        """)
        #expect(event.kind == .notification(.other("agent_needs_input"), message: "m"))
    }

    @Test func stopCarriesLastAssistantMessage() throws {
        let event = try decode("""
        {"session_id":"\(sid)","hook_event_name":"Stop","stop_hook_active":false,
         "last_assistant_message":"14 files generated, build green","background_tasks":[],"session_crons":[]}
        """)
        #expect(event.kind == .stop(lastAssistantMessage: "14 files generated, build green"))
    }

    @Test func stopFailureRateLimitWithDetails() throws {
        let event = try decode("""
        {"session_id":"\(sid)","hook_event_name":"StopFailure","error":"rate_limit","error_details":"429 Too Many Requests"}
        """)
        #expect(event.kind == .stopFailure(.rateLimit, details: "429 Too Many Requests"))
    }

    @Test func stopFailureUnknownErrorIsKeptVerbatim() throws {
        let event = try decode("""
        {"session_id":"\(sid)","hook_event_name":"StopFailure","error":"max_output_tokens"}
        """)
        #expect(event.kind == .stopFailure(.other("max_output_tokens"), details: nil))
    }

    @Test func sessionEndReason() throws {
        let event = try decode("""
        {"session_id":"\(sid)","hook_event_name":"SessionEnd","reason":"prompt_input_exit"}
        """)
        #expect(event.kind == .sessionEnd(reason: "prompt_input_exit"))
    }

    @Test func unknownEventNameIsKept() throws {
        let event = try decode("""
        {"session_id":"\(sid)","hook_event_name":"PreCompact"}
        """)
        #expect(event.kind == .other(name: "PreCompact"))
    }

    @Test func missingSessionIDIsRejected() {
        #expect(throws: HookEventError.missingField("session_id")) {
            try decode(#"{"hook_event_name":"Stop"}"#)
        }
    }

    @Test func emptySessionIDIsRejected() {
        #expect(throws: HookEventError.missingField("session_id")) {
            try decode(#"{"session_id":"","hook_event_name":"Stop"}"#)
        }
    }

    @Test func missingEventNameIsRejected() {
        #expect(throws: HookEventError.missingField("hook_event_name")) {
            try decode(#"{"session_id":"abc"}"#)
        }
    }

    @Test func toolEventWithoutToolNameIsRejected() {
        #expect(throws: HookEventError.missingField("tool_name")) {
            try decode(#"{"session_id":"abc","hook_event_name":"PreToolUse"}"#)
        }
    }

    @Test func malformedJSONIsRejected() {
        #expect(throws: HookEventError.invalidJSON) {
            try decode("{not json")
        }
    }

    @Test func emptyInputIsRejected() {
        #expect(throws: HookEventError.invalidJSON) {
            try decode("")
        }
    }
}
