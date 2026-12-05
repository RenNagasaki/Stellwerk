# M0 spike: how Stellwerk observes Claude Code sessions

Tested 2026-12-05 against Claude Code 2.1.337 by driving the interactive `claude` TUI in a PTY.
Only documented mechanisms are used: hooks, the status line command, CLI flags.

## Results

| Question | Result | Evidence |
|---|---|---|
| Are hooks passed with `--settings <json>` added to the user's own hooks? | **Yes.** User, project and `--settings` hooks all ran for the same event. No settings file is written. | debug log of a run with all setting sources |
| Does `PermissionRequest` fire at once? | **Yes**, ~0.1 s after `PreToolUse`. `Notification` `permission_prompt` follows ~6 s later. | event log, run C |
| Does a slow `PermissionRequest` hook block the TUI dialog? | **No.** The dialog was visible while the hook was still sleeping. A hook that only reports and returns no decision is safe. | screen dump during the hook |
| Is `Notification` `idle_prompt` usable? | Fires ~60 s after `Stop`. Too slow for "done"; `Stop` is the signal. | event log, run B |
| Does `SessionEnd` carry a reason? | Yes (`prompt_input_exit` on normal exit). It does **not** fire when the process is killed; the PTY exit is the authoritative end. | runs B and C |
| Status line JSON | Contains `rate_limits.five_hour/seven_day` (`used_percentage`, `resets_at` epoch s), `cost.total_cost_usd`, `context_window.total_input_tokens/total_output_tokens/used_percentage`, `model.id/display_name`. No per-model weekly limit. | recorded payload |
| Does a `statusLine` in `--settings` replace the user's? | Yes (scalar key). Stellwerk must wrap: record the JSON, then run the user's effective `statusLine` command (local > project > user) and pass its output through. | run A |
| Does `--resume <id>` work after the process ended, also from another directory? | **Yes**, both. Moving a session into a worktree = end it, `--resume` from the worktree directory. | runs D/E |
| Usage limit arrives as `StopFailure` `error=rate_limit`? | **Not checkable** without hitting the limit. Fallback: status line `used_percentage >= 100`. Re-check when a limit is hit. | - |
| `claude agents --json` | Lists all running sessions (also ones not started by Stellwerk) with `pid`, `cwd`, `kind`, `sessionId`, `name`, `status` (`idle`, `busy`, ...). Useful as a cross-check and to discover foreign sessions; not a replacement for hooks (no waiting reason, no limits). | CLI run |

## Pitfalls seen

- A new folder shows Claude Code's trust dialog first; the default answer is "No, exit". The user answers it in the
  terminal; Stellwerk must not press keys for the user.
- Pressing Enter blindly at an unknown prompt can trigger setup dialogs of Claude Code (seen: auto mode setup).
  Stellwerk never sends keystrokes the user did not type, except the documented pause/resume flow.
- Harmless read-only commands (e.g. `date`) are allowed without a prompt, so not every tool call produces a
  `PermissionRequest`.

## Resulting design

- Launch: `claude --session-id <uuid> --settings <generated json>` in the session's cwd, inside an embedded
  terminal view (SwiftTerm). The generated settings add report-only hooks and the status line wrapper.
- Hook bridge: a small helper in the app bundle forwards each hook's stdin JSON to the app over a local Unix socket.
  It never returns a decision.
- Status mapping: running = `UserPromptSubmit`/`PreToolUse`/`PostToolUse`; waiting = `PermissionRequest`,
  `Elicitation`, `PreToolUse` with `AskUserQuestion`; done = `Stop`; error = `StopFailure` (not rate limit) or
  unexpected process exit; limit = `StopFailure` `rate_limit` or a window at 100 %; paused = ended by Stellwerk's
  pause, resumable with `--resume`.
- Parsers for both payloads live in `StellwerkCore` (`HookEvent`, `StatusLineSnapshot`).
