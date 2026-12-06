import Foundation

/// Bash stand-in for `claude`: answers `agents --json` from `$STUB_AGENTS`, else sets the M2 T0 titles and runs
/// the `--settings` hooks with recorded payloads for the events in `./events` and for each line typed into it.
enum StubClaude {
    static let pidFileName = "stub.pid"
    static let titleFileName = "title"
    static let eventsFileName = "events"
    static let agentsVariable = "STUB_AGENTS"

    static func write(to directory: URL) throws -> URL {
        let url = directory.appendingPathComponent("claude")
        try script.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    static let script = #"""
    #!/bin/bash
    if [ "$1" = "agents" ] && [ "$2" = "--json" ]; then
        cat "$STUB_AGENTS"
        exit 0
    fi

    echo $$ > stub.pid.tmp && mv stub.pid.tmp stub.pid

    settings=""
    sid=""
    while [ $# -gt 0 ]; do
        case "$1" in
            --settings) settings="$2"; shift ;;
            --session-id) sid="$2"; shift ;;
        esac
        shift
    done

    payload() {
        case "$1" in
            UserPromptSubmit)
                printf '{"session_id":"%s","cwd":"%s","permission_mode":"default","hook_event_name":"UserPromptSubmit","prompt":"Run exactly this bash command and nothing else: mkdir -p out && touch out/marker.txt"}' "$sid" "$PWD" ;;
            PreToolUse)
                printf '{"session_id":"%s","transcript_path":"/Users/example/.claude/projects/-Users-example-demo/00000007-0000-4000-8000-000000000007.jsonl","cwd":"%s","scratchpad_dir":"/tmp/example-scratchpad","prompt_id":"00000008-0000-4000-8000-000000000008","permission_mode":"default","effort":{"level":"medium"},"hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"touch marker.txt","description":"Create empty marker.txt in the current directory"},"tool_use_id":"toolu_00000004"}' "$sid" "$PWD" ;;
            PermissionRequest)
                printf '{"session_id":"%s","transcript_path":"/Users/example/.claude/projects/-Users-example-demo/00000007-0000-4000-8000-000000000007.jsonl","cwd":"%s","scratchpad_dir":"/tmp/example-scratchpad","prompt_id":"00000008-0000-4000-8000-000000000008","permission_mode":"default","effort":{"level":"medium"},"hook_event_name":"PermissionRequest","tool_name":"Bash","tool_input":{"command":"touch marker.txt","description":"Create empty marker.txt in the current directory"},"permission_suggestions":[{"type":"addDirectories","directories":["/Users/example/demo"],"destination":"session"},{"type":"setMode","mode":"acceptEdits","destination":"session"}]}' "$sid" "$PWD" ;;
            Stop)
                printf '{"session_id":"%s","cwd":"%s","permission_mode":"default","hook_event_name":"Stop","stop_hook_active":false,"last_assistant_message":"14 files generated, build green","background_tasks":[],"session_crons":[]}' "$sid" "$PWD" ;;
        esac
    }

    emit() {
        [ -n "$settings" ] || return
        local base="hooks.$1.0.hooks.0"
        local command count i
        command=$(plutil -extract "$base.command" raw -o - "$settings") || return
        count=$(plutil -extract "$base.args" raw -o - "$settings") || return
        local args=()
        i=0
        while [ "$i" -lt "$count" ]; do
            args+=("$(plutil -extract "$base.args.$i" raw -o - "$settings")")
            i=$((i + 1))
        done
        payload "$1" | "$command" "${args[@]}"
    }

    title=$(cat title 2>/dev/null)
    printf '\033]0;Claude Code\007'
    printf '\033]0;\342\227\220 %s\007' "$title"
    for event in $(cat events 2>/dev/null); do
        emit "$event"
    done
    printf '\033]0;\342\234\263 %s\007' "$title"

    while IFS= read -r line; do
        for event in $line; do
            emit "$event"
        done
    done
    """#
}
