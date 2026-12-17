import Foundation
import Testing
@testable import StellwerkCore

// Payload shapes recorded from Claude Code 2.1.337 (M0 spike), paths anonymized.
private func decode(_ json: String) throws -> HookEvent {
    try HookEvent.decode(Data(json.utf8))
}

private let sid = "d1a31bad-da6b-4e0a-953e-027e516bff3f"

// Recorded with Claude Code 2.1.337 for M1 (docs/m0-spike.md, "Recorded payloads (M1)").
let recordedPreToolUseBash = """
{"session_id":"00000001-0000-4000-8000-000000000001","cwd":"/Users/example/demo","permission_mode":"auto","effort":{"level":"medium"},"hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"mkdir -p out && touch out/marker.txt","description":"Create out directory and marker.txt file"},"tool_use_id":"toolu_00000002"}
"""
let recordedPostToolUseBash = """
{"session_id":"00000001-0000-4000-8000-000000000001","cwd":"/Users/example/demo","permission_mode":"auto","effort":{"level":"medium"},"hook_event_name":"PostToolUse","tool_name":"Bash","tool_input":{"command":"mkdir -p out && touch out/marker.txt","description":"Create out directory and marker.txt file"},"tool_response":{"stdout":"","stderr":"","interrupted":false},"tool_use_id":"toolu_00000002","duration_ms":180}
"""
let recordedPostToolUseFailure = """
{"session_id":"00000001-0000-4000-8000-000000000001","cwd":"/Users/example/demo","permission_mode":"auto","effort":{"level":"medium"},"hook_event_name":"PostToolUseFailure","tool_name":"Read","tool_input":{"file_path":"/Users/example/demo/does-not-exist.txt"},"tool_use_id":"toolu_00000003","error":"File does not exist. Note: your current working directory is /Users/example/demo.","is_interrupt":false,"duration_ms":6}
"""
let recordedSessionEndClear = """
{"session_id":"00000001-0000-4000-8000-000000000001","cwd":"/Users/example/demo","hook_event_name":"SessionEnd","reason":"clear"}
"""
let recordedSessionStartClear = """
{"session_id":"00000004-0000-4000-8000-000000000004","cwd":"/Users/example/demo","hook_event_name":"SessionStart","source":"clear"}
"""
let recordedPreCompact = """
{"session_id":"00000004-0000-4000-8000-000000000004","cwd":"/Users/example/demo","hook_event_name":"PreCompact","trigger":"manual","custom_instructions":null}
"""
let recordedSessionStartCompact = """
{"session_id":"00000004-0000-4000-8000-000000000004","cwd":"/Users/example/demo","hook_event_name":"SessionStart","source":"compact","model":"claude-haiku-5-5"}
"""
let recordedPostCompact = """
{"session_id":"00000004-0000-4000-8000-000000000004","cwd":"/Users/example/demo","hook_event_name":"PostCompact","trigger":"manual","compact_summary":"<analysis>\\nThe conversation is short. The user cleared the s..."}
"""

// Recorded with Claude Code 2.1.337 for M2 (docs/m0-spike.md, "Recorded payloads (M2)").
let recordedM2PreToolUseBash = """
{"session_id":"00000007-0000-4000-8000-000000000007","transcript_path":"/Users/example/.claude/projects/-Users-example-demo/00000007-0000-4000-8000-000000000007.jsonl","cwd":"/Users/example/demo","scratchpad_dir":"/tmp/example-scratchpad","prompt_id":"00000008-0000-4000-8000-000000000008","permission_mode":"default","effort":{"level":"medium"},"hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"touch marker.txt","description":"Create empty marker.txt in the current directory"},"tool_use_id":"toolu_00000004"}
"""
let recordedM2PermissionRequestBash = """
{"session_id":"00000007-0000-4000-8000-000000000007","transcript_path":"/Users/example/.claude/projects/-Users-example-demo/00000007-0000-4000-8000-000000000007.jsonl","cwd":"/Users/example/demo","scratchpad_dir":"/tmp/example-scratchpad","prompt_id":"00000008-0000-4000-8000-000000000008","permission_mode":"default","effort":{"level":"medium"},"hook_event_name":"PermissionRequest","tool_name":"Bash","tool_input":{"command":"touch marker.txt","description":"Create empty marker.txt in the current directory"},"permission_suggestions":[{"type":"addDirectories","directories":["/Users/example/demo"],"destination":"session"},{"type":"setMode","mode":"acceptEdits","destination":"session"}]}
"""
let recordedM2PreToolUseAskUserQuestion = """
{"session_id":"00000007-0000-4000-8000-000000000007","transcript_path":"/Users/example/.claude/projects/-Users-example-demo/00000007-0000-4000-8000-000000000007.jsonl","cwd":"/Users/example/demo","scratchpad_dir":"/tmp/example-scratchpad","prompt_id":"00000008-0000-4000-8000-000000000008","permission_mode":"default","effort":{"level":"medium"},"hook_event_name":"PreToolUse","tool_name":"AskUserQuestion","tool_input":{"questions":[{"question":"Möchtest du lieber Tee oder Kaffee?","header":"Getränk","options":[{"label":"Tee","description":"Du bevorzugst Tee."},{"label":"Kaffee","description":"Du bevorzugst Kaffee."}],"multiSelect":false}]},"tool_use_id":"toolu_00000006"}
"""
let recordedM2PermissionRequestAskUserQuestion = """
{"session_id":"00000007-0000-4000-8000-000000000007","transcript_path":"/Users/example/.claude/projects/-Users-example-demo/00000007-0000-4000-8000-000000000007.jsonl","cwd":"/Users/example/demo","scratchpad_dir":"/tmp/example-scratchpad","prompt_id":"00000008-0000-4000-8000-000000000008","permission_mode":"default","effort":{"level":"medium"},"hook_event_name":"PermissionRequest","tool_name":"AskUserQuestion","tool_input":{"questions":[{"question":"Möchtest du lieber Tee oder Kaffee?","header":"Getränk","options":[{"label":"Tee","description":"Du bevorzugst Tee."},{"label":"Kaffee","description":"Du bevorzugst Kaffee."}],"multiSelect":false}]}}
"""

private let recordedPermissionRequest = """
{"session_id":"\(sid)","cwd":"/tmp/x","permission_mode":"default","effort":{"level":"medium"},
 "hook_event_name":"PermissionRequest","tool_name":"Bash",
 "tool_input":{"command":"mkdir -p out && touch out/marker.txt"},
 "permission_suggestions":[{"type":"addRules","rules":[{"toolName":"Bash","ruleContent":"mkdir -p out"}]}]}
"""
private let recordedPermissionPrompt = """
{"session_id":"\(sid)","hook_event_name":"Notification","message":"Claude needs your permission","notification_type":"permission_prompt"}
"""
private let recordedStop = """
{"session_id":"\(sid)","hook_event_name":"Stop","stop_hook_active":false,
 "last_assistant_message":"14 files generated, build green","background_tasks":[],"session_crons":[]}
"""
// The rate_limit shape follows the hooks docs; a real limit has not been hit yet (re-check in M6).
private let documentedStopFailureRateLimit = """
{"session_id":"\(sid)","hook_event_name":"StopFailure","error":"rate_limit","error_details":"429 Too Many Requests"}
"""
private let recordedStopFailureModelNotFound = """
{"session_id":"\(sid)","cwd":"/Users/example/demo","effort":{"level":"high"},"hook_event_name":"StopFailure","error":"model_not_found","last_assistant_message":"There's an issue with the selected model (claude-nonexistent-9). It may not exist or you may not have access to it. Run --model to pick a different model."}
"""

private let recordedUserPromptSubmit = """
{"session_id":"\(sid)","cwd":"/Users/example/demo","permission_mode":"default","hook_event_name":"UserPromptSubmit","prompt":"Run exactly this bash command and nothing else: mkdir -p out && touch out/marker.txt"}
"""

private let recordedPayloadPerEvent: [String: String] = [
    "SessionStart": recordedSessionStartClear,
    "UserPromptSubmit": recordedUserPromptSubmit,
    "PreToolUse": recordedPreToolUseBash,
    "PermissionRequest": recordedPermissionRequest,
    "PostToolUse": recordedPostToolUseBash,
    "PostToolUseFailure": recordedPostToolUseFailure,
    "Notification": recordedPermissionPrompt,
    "Stop": recordedStop,
    "StopFailure": recordedStopFailureModelNotFound,
    "SessionEnd": recordedSessionEndClear,
    "PreCompact": recordedPreCompact,
    "PostCompact": recordedPostCompact,
    "SubagentStart": recordedSubagentStart,
    "SubagentStop": recordedSubagentStopWaiting,
]

@Suite struct HookEventTests {
    @Test func sessionStartCarriesSourceAndCwd() throws {
        let event = try decode("""
        {"session_id":"\(sid)","transcript_path":"/Users/example/.claude/projects/x/\(sid).jsonl",
         "cwd":"/Users/example/claude-sessions/demo","hook_event_name":"SessionStart","source":"resume","model":"claude-haiku-5-5"}
        """)
        #expect(event == HookEvent(sessionID: sid, cwd: "/Users/example/claude-sessions/demo",
                                   permissionMode: nil, kind: .sessionStart(source: "resume")))
    }

    @Test func permissionRequestKeepsToolAndModeButHasNoToolUseID() throws {
        let event = try decode(recordedPermissionRequest)
        #expect(event.kind == .permissionRequest(tool: "Bash"))
        #expect(event.permissionMode == "default")
        #expect(event.toolUseID == nil)
    }

    @Test func permissionPromptNotification() throws {
        let event = try decode(recordedPermissionPrompt)
        #expect(event.kind == .notification(.permissionPrompt, message: "Claude needs your permission"))
    }

    @Test func preToolUseCarriesToolUseID() throws {
        let event = try decode(recordedPreToolUseBash)
        #expect(event == HookEvent(sessionID: "00000001-0000-4000-8000-000000000001", cwd: "/Users/example/demo",
                                   permissionMode: "auto", kind: .preToolUse(tool: "Bash"),
                                   toolUseID: "toolu_00000002"))
    }

    @Test func envelopeOfPreToolUseCarriesTheSummary() throws {
        let envelope = try #require(HookEnvelope.make(from: Data(recordedM2PreToolUseBash.utf8)))
        let event = try HookEvent.decode(envelope)
        #expect(event.kind == .preToolUse(tool: "Bash", summary: "touch marker.txt"))
        #expect(event.toolUseID == "toolu_00000004")
    }

    @Test func envelopeOfPermissionRequestCarriesTheSummary() throws {
        let bash = try HookEvent.decode(#require(HookEnvelope.make(from: Data(recordedM2PermissionRequestBash.utf8))))
        #expect(bash.kind == .permissionRequest(tool: "Bash", summary: "touch marker.txt"))
        let question = try HookEvent.decode(
            #require(HookEnvelope.make(from: Data(recordedM2PermissionRequestAskUserQuestion.utf8)))
        )
        #expect(question.kind == .permissionRequest(tool: "AskUserQuestion", summary: "Möchtest du lieber Tee oder Kaffee?"))
    }

    @Test func payloadWithoutToolSummaryHasNoSummary() throws {
        #expect(try decode(recordedM2PreToolUseBash).kind == .preToolUse(tool: "Bash", summary: nil))
        #expect(try decode(recordedM2PermissionRequestBash).kind == .permissionRequest(tool: "Bash", summary: nil))
    }

    @Test func toolSummaryFieldIsReadOnlyForPreToolUseAndPermissionRequest() throws {
        let pre = try decode(#"{"session_id":"s","hook_event_name":"PreToolUse","tool_name":"Grep","tool_summary":"TODO"}"#)
        #expect(pre.kind == .preToolUse(tool: "Grep", summary: "TODO"))
        let post = try decode(#"{"session_id":"s","hook_event_name":"PostToolUse","tool_name":"Grep","tool_summary":"TODO"}"#)
        #expect(post.kind == .postToolUse(tool: "Grep"))
    }

    @Test func stopFailureCarriesDetailsAndLastMessage() throws {
        let event = try decode("""
        {"session_id":"\(sid)","hook_event_name":"StopFailure","error":"server_error","error_details":"500 Internal","last_assistant_message":"API Error"}
        """)
        #expect(event.kind == .stopFailure(.serverError, details: "500 Internal", lastAssistantMessage: "API Error"))
    }

    @Test func postToolUseCarriesToolUseID() throws {
        let event = try decode(recordedPostToolUseBash)
        #expect(event.kind == .postToolUse(tool: "Bash"))
        #expect(event.toolUseID == "toolu_00000002")
    }

    @Test func postToolUseFailureCarriesErrorAndInterruptFlag() throws {
        let event = try decode(recordedPostToolUseFailure)
        #expect(event.kind == .postToolUseFailure(
            tool: "Read",
            error: "File does not exist. Note: your current working directory is /Users/example/demo.",
            isInterrupt: false))
        #expect(event.toolUseID == "toolu_00000003")
    }

    @Test func postToolUseFailureInterrupted() throws {
        let event = try decode("""
        {"session_id":"\(sid)","hook_event_name":"PostToolUseFailure","tool_name":"Bash","tool_use_id":"toolu_9","error":"Interrupted","is_interrupt":true}
        """)
        #expect(event.kind == .postToolUseFailure(tool: "Bash", error: "Interrupted", isInterrupt: true))
    }

    @Test func preCompactTrigger() throws {
        let event = try decode(recordedPreCompact)
        #expect(event.kind == .preCompact(trigger: "manual"))
        #expect(event.sessionID == "00000004-0000-4000-8000-000000000004")
    }

    @Test func postCompactTrigger() throws {
        let event = try decode(recordedPostCompact)
        #expect(event.kind == .postCompact(trigger: "manual"))
    }

    @Test func compactWithoutTriggerIsRejected() {
        #expect(throws: HookEventError.missingField("trigger")) {
            try decode(#"{"session_id":"abc","hook_event_name":"PostCompact"}"#)
        }
    }

    @Test func clearEndsTheOldSessionAndStartsANewOne() throws {
        let end = try decode(recordedSessionEndClear)
        let start = try decode(recordedSessionStartClear)
        #expect(end.kind == .sessionEnd(reason: "clear"))
        #expect(end.sessionID == "00000001-0000-4000-8000-000000000001")
        #expect(start.kind == .sessionStart(source: "clear"))
        #expect(start.sessionID == "00000004-0000-4000-8000-000000000004")
    }

    @Test func sessionStartAfterCompact() throws {
        let event = try decode(recordedSessionStartCompact)
        #expect(event.kind == .sessionStart(source: "compact"))
    }

    @Test func everySubscribedEventDecodesToAKnownKind() throws {
        for name in SubscribedHookEvents.names {
            guard let payload = recordedPayloadPerEvent[name] else {
                Issue.record("missing recorded payload for \(name)")
                continue
            }
            let event = try decode(payload)
            #expect(event.kind != .other(name: name), "\(name)")
        }
    }

    @Test func userPromptSubmitIsRecognized() throws {
        let event = try decode(recordedUserPromptSubmit)
        #expect(event.kind == .userPromptSubmit)
        #expect(event.permissionMode == "default")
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
        let event = try decode(recordedStop)
        #expect(event.kind == .stop(lastAssistantMessage: "14 files generated, build green"))
    }

    @Test func stopFailureRateLimitWithDetails() throws {
        let event = try decode(documentedStopFailureRateLimit)
        #expect(event.kind == .stopFailure(.rateLimit, details: "429 Too Many Requests"))
    }

    @Test func recordedModelNotFoundStopFailure() throws {
        let event = try decode(recordedStopFailureModelNotFound)
        #expect(event.kind == .stopFailure(
            .other("model_not_found"), details: nil,
            lastAssistantMessage: "There's an issue with the selected model (claude-nonexistent-9). It may not exist or you may not have access to it. Run --model to pick a different model."
        ))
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
        {"session_id":"\(sid)","hook_event_name":"TaskCompleted"}
        """)
        #expect(event.kind == .other(name: "TaskCompleted"))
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
