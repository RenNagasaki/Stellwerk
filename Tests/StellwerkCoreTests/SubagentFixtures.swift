import Foundation

// Recorded with Claude Code 2.1.341 (docs/m0-spike.md, "Subagents (T0, 2026-12-10)"), paths anonymized.
let recordedSubagentStart = """
{"session_id":"1ba30e8d-2fe8-471f-ad11-6594c1ce6396","transcript_path":"/Users/me/.claude/projects/-tmp-probe/1ba30e8d-2fe8-471f-ad11-6594c1ce6396.jsonl","cwd":"/tmp/probe","prompt_id":"b07b7100-d3a9-4375-acdc-06d920ec9114","agent_id":"a6445490118c0b50a","agent_type":"general-purpose","hook_event_name":"SubagentStart"}
"""
let recordedSubagentStopInternal = """
{"session_id":"1ba30e8d-2fe8-471f-ad11-6594c1ce6396","transcript_path":"/Users/me/.claude/projects/-tmp-probe/1ba30e8d-2fe8-471f-ad11-6594c1ce6396.jsonl","cwd":"/tmp/probe","permission_mode":"auto","agent_id":"a655479dc09df01b7","agent_type":"","hook_event_name":"SubagentStop","stop_hook_active":false,"agent_transcript_path":"/Users/me/.claude/projects/-tmp-probe/1ba30e8d-2fe8-471f-ad11-6594c1ce6396/subagents/agent-a655479dc09df01b7.jsonl","last_assistant_message":"is it finished yet?","background_tasks":[{"id":"a6445490118c0b50a","type":"subagent","status":"running","description":"Sleep 30 then finish","agent_type":"general-purpose"}],"session_crons":[]}
"""
let recordedSubagentPreToolUseBash = """
{"session_id":"1ba30e8d-2fe8-471f-ad11-6594c1ce6396","transcript_path":"/Users/me/.claude/projects/-tmp-probe/1ba30e8d-2fe8-471f-ad11-6594c1ce6396.jsonl","cwd":"/tmp/probe","permission_mode":"auto","agent_id":"a6445490118c0b50a","agent_type":"general-purpose","hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"sleep 30","description":"Wait 30 seconds in background","run_in_background":true},"tool_use_id":"toolu_012FnSu5TFkd11AvxvF7XCr9"}
"""
let recordedSubagentStopWaiting = """
{"session_id":"1ba30e8d-2fe8-471f-ad11-6594c1ce6396","transcript_path":"/Users/me/.claude/projects/-tmp-probe/1ba30e8d-2fe8-471f-ad11-6594c1ce6396.jsonl","cwd":"/tmp/probe","permission_mode":"auto","agent_id":"a6445490118c0b50a","agent_type":"general-purpose","hook_event_name":"SubagentStop","stop_hook_active":false,"agent_transcript_path":"/Users/me/.claude/projects/-tmp-probe/1ba30e8d-2fe8-471f-ad11-6594c1ce6396/subagents/agent-a6445490118c0b50a.jsonl","last_assistant_message":"Waiting for the background sleep to finish.","background_tasks":[{"id":"a6445490118c0b50a","type":"subagent","status":"running","description":"Sleep 30 then finish","agent_type":"general-purpose"},{"id":"bwc2oywbg","type":"shell","status":"running","description":"Wait 30 seconds in background","command":"sleep 30"},{"id":"b4uj7rruf","type":"monitor","status":"running","description":"wait for background sleep 30 to exit","command":"until ! pgrep -qf \\"^sleep 30$\\"; do sleep 1; done; echo \\"sleep 30 finished\\""}],"session_crons":[]}
"""
let recordedStopWithSubagent = """
{"session_id":"1ba30e8d-2fe8-471f-ad11-6594c1ce6396","transcript_path":"/Users/me/.claude/projects/-tmp-probe/1ba30e8d-2fe8-471f-ad11-6594c1ce6396.jsonl","cwd":"/tmp/probe","permission_mode":"auto","hook_event_name":"Stop","stop_hook_active":false,"last_assistant_message":"started","background_tasks":[{"id":"a6445490118c0b50a","type":"subagent","status":"running","description":"Sleep 30 then finish","agent_type":"general-purpose"}],"session_crons":[]}
"""
let recordedStopAfterSubagent = """
{"session_id":"1ba30e8d-2fe8-471f-ad11-6594c1ce6396","transcript_path":"/Users/me/.claude/projects/-tmp-probe/1ba30e8d-2fe8-471f-ad11-6594c1ce6396.jsonl","cwd":"/tmp/probe","permission_mode":"auto","hook_event_name":"Stop","stop_hook_active":false,"last_assistant_message":"The subagent finished.","background_tasks":[],"session_crons":[]}
"""
