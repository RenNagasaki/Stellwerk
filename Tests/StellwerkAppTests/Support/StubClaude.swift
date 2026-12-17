import Foundation

/// Bash stand-in for `claude`: answers `agents --json` from `$STUB_AGENTS`. Otherwise it records its pid and
/// arguments, exits at once with the code in `./exit-early` when that file exists, else sets the M2 T0 titles,
/// runs the `--settings` hooks with recorded payloads: `SessionStart` (`source` `resume` for `--resume <id>`,
/// whose id becomes the `session_id`), the events in `./events`, `UserPromptSubmit` and `Stop` for a prompt
/// after `--`, then the events of each line typed into it. The pseudo event `WriteFile` writes `written.txt`
/// (three lines) into its working folder. SIGUSR1 makes it exit with code 0, SIGUSR2 ends the turn with a
/// `Stop` hook.
enum StubClaude {
    static let pidFileName = "stub.pid"
    /// Every pid of every start in the folder, one per line.
    static let pidsFileName = "stub.pids"
    /// The arguments of every start, one line per start, separated by tabs.
    static let argvFileName = "argv.log"
    static let exitEarlyFileName = "exit-early"
    static let titleFileName = "title"
    static let eventsFileName = "events"
    static let agentsVariable = "STUB_AGENTS"
    static let writtenFileName = "written.txt"
    /// Every file the stub itself writes into its working folder.
    static let ownFiles = [argvFileName, pidsFileName, pidFileName, "stub.pid.tmp", exitEarlyFileName, titleFileName,
                           eventsFileName]

    /// The recorded starts in `folder`, oldest first.
    static func starts(in folder: URL) -> [[String]] {
        guard let text = try? String(contentsOf: folder.appendingPathComponent(argvFileName), encoding: .utf8) else {
            return []
        }
        return text.split(separator: "\n").map { $0.split(separator: "\t", omittingEmptySubsequences: false).map(String.init) }
    }

    static func pids(in folder: URL) -> [Int32] {
        guard let text = try? String(contentsOf: folder.appendingPathComponent(pidsFileName), encoding: .utf8) else {
            return []
        }
        return text.split(separator: "\n").compactMap { Int32($0.trimmingCharacters(in: .whitespaces)) }
    }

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

    (IFS=$'\t'; printf '%s\n' "$*") >> argv.log
    echo $$ >> stub.pids
    echo $$ > stub.pid.tmp && mv stub.pid.tmp stub.pid

    settings=""
    sid=""
    source="startup"
    prompt=""
    while [ $# -gt 0 ]; do
        case "$1" in
            --settings) settings="$2"; shift ;;
            --session-id) sid="$2"; shift ;;
            --resume) sid="$2"; source="resume"; shift ;;
            --) shift; prompt="$*"; break ;;
        esac
        shift
    done

    trap 'exit 0' USR1

    if [ -f exit-early ]; then
        exit "$(cat exit-early)"
    fi

    payload() {
        case "$1" in
            SessionStart)
                printf '{"session_id":"%s","cwd":"%s","hook_event_name":"SessionStart","source":"%s"}' "$sid" "$PWD" "$source" ;;
            UserPromptSubmit)
                printf '{"session_id":"%s","cwd":"%s","permission_mode":"default","hook_event_name":"UserPromptSubmit","prompt":"Run exactly this bash command and nothing else: mkdir -p out && touch out/marker.txt"}' "$sid" "$PWD" ;;
            PreToolUse)
                printf '{"session_id":"%s","transcript_path":"/Users/example/.claude/projects/-Users-example-demo/00000007-0000-4000-8000-000000000007.jsonl","cwd":"%s","scratchpad_dir":"/tmp/example-scratchpad","prompt_id":"00000008-0000-4000-8000-000000000008","permission_mode":"default","effort":{"level":"medium"},"hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"touch marker.txt","description":"Create empty marker.txt in the current directory"},"tool_use_id":"toolu_00000004"}' "$sid" "$PWD" ;;
            PermissionRequest)
                printf '{"session_id":"%s","transcript_path":"/Users/example/.claude/projects/-Users-example-demo/00000007-0000-4000-8000-000000000007.jsonl","cwd":"%s","scratchpad_dir":"/tmp/example-scratchpad","prompt_id":"00000008-0000-4000-8000-000000000008","permission_mode":"default","effort":{"level":"medium"},"hook_event_name":"PermissionRequest","tool_name":"Bash","tool_input":{"command":"touch marker.txt","description":"Create empty marker.txt in the current directory"},"permission_suggestions":[{"type":"addDirectories","directories":["/Users/example/demo"],"destination":"session"},{"type":"setMode","mode":"acceptEdits","destination":"session"}]}' "$sid" "$PWD" ;;
            PostToolUse)
                printf '{"session_id":"%s","cwd":"%s","permission_mode":"auto","effort":{"level":"medium"},"hook_event_name":"PostToolUse","tool_name":"Bash","tool_input":{"command":"mkdir -p out && touch out/marker.txt","description":"Create out directory and marker.txt file"},"tool_response":{"stdout":"","stderr":"","interrupted":false},"tool_use_id":"toolu_00000004","duration_ms":180}' "$sid" "$PWD" ;;
            Stop)
                printf '{"session_id":"%s","cwd":"%s","permission_mode":"default","hook_event_name":"Stop","stop_hook_active":false,"last_assistant_message":"14 files generated, build green","background_tasks":[],"session_crons":[]}' "$sid" "$PWD" ;;
        esac
    }

    emit() {
        if [ "$1" = "WriteFile" ]; then
            printf 'one\ntwo\nthree\n' > written.txt
            return
        fi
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

    trap 'emit Stop' USR2

    title=$(cat title 2>/dev/null)
    printf '\033]0;Claude Code\007'
    printf '\033]0;\342\227\220 %s\007' "$title"
    emit SessionStart
    for event in $(cat events 2>/dev/null); do
        emit "$event"
    done
    if [ -n "$prompt" ]; then
        emit UserPromptSubmit
        emit Stop
    fi
    printf '\033]0;\342\234\263 %s\007' "$title"

    while IFS= read -r line; do
        for event in $line; do
            emit "$event"
        done
    done
    """#
}
