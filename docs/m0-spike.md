# M0 spike: how Stellwerk observes Claude Code sessions

Tested 2026-12-05 against Claude Code 2.1.337 by driving the interactive `claude` TUI in a PTY.
Only documented mechanisms are used: hooks, the status line command, CLI flags. One exception, for token usage
only: the transcript JSONL files (undocumented format; version and fields in "Session usage from transcripts").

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
| Any hook before the trust dialog is answered? (M1 T0) | **No.** No hook and no status line run until the folder is trusted. Answering "No" (or Esc) exits with code 0. | event log, run a |
| Events after a permission dialog answered "No"/Esc (M1 T0) | **None.** No `Stop`, no `PostToolUse*`; only a status line refresh. Hooks alone leave the session looking "waiting". | event log, run c (`--permission-mode default`) |
| Events after Esc during a running tool (M1 T0) | **None.** No `Stop`, no `PostToolUseFailure`, no status line refresh. Hooks alone leave it "running". | event log, run d |
| `claude agents --json` status after those interrupts (M1 T0) | Correct within 3 s: `busy` during the tool, `waiting` while a permission dialog is open, `idle` after Esc in both cases. A call takes ~0.13 s. Entry fields: `pid`, `cwd`, `kind`, `startedAt`, `sessionId`, `name`, `status`. | CLI runs during run e |
| `permission_prompt` notification after a quick "Yes" (M1 T0) | Does not fire when the dialog is answered within ~1 s. | event log, run k |
| `claude agents --json` status around dialogs (2.1.340, 2026-12-09) | `waiting` while an `AskUserQuestion` dialog or a permission dialog is open, set within ~0.5 s of the `PermissionRequest`; `busy` right after the answer. A permission answered "No" with a typed reason (Tab to amend) fires **no hook**: `busy` for the next ~6 s of model work, then `Stop`. So `busy` ends a waiting status after the quiet period. MCP elicitation dialogs not measured: the tracker keeps them waiting on `busy`. | pty-driven run, probe sampled every 0.5 s, event log |
| `PostToolUseFailure` (M1 T0) | Exists: `tool_name`, `tool_input`, `tool_use_id`, `error`, `is_interrupt`, `duration_ms`. Fired for a Read of a missing file. | recorded payload |
| `tool_use_id` (M1 T0) | On `PreToolUse`, `PostToolUse`, `PostToolUseFailure`; **not** on `PermissionRequest` (also stated by the hooks docs). | recorded payloads |
| `/clear` (M1 T0) | `SessionEnd` `reason=clear`, then `SessionStart` `source=clear` with a **new** `session_id`, same process. | event log, run e |
| `/compact` (M1 T0) | No `UserPromptSubmit`. `PreCompact` (`trigger=manual`), `SessionStart` `source=compact` (same id), `PostCompact` (`trigger=manual`). | event log, run f |
| Process exit (M1 T0) | `/exit` and Ctrl+C twice: code 0 (`SessionEnd` `prompt_input_exit`). SIGTERM: code 143, SIGHUP: code 129 (both with `SessionEnd` `other`). SIGKILL: signal 9, no `SessionEnd`. Ctrl+D on an empty prompt does not exit. | runs h |
| Hook command forms (M1 T0) | Exec form `{"command": "<exe>", "args": [...]}` works (no shell, no quoting). The docs also offer `async: true`. Unknown event names are skipped with a warning. | run h, hooks docs |
| Settings precedence (M1 T0, docs) | managed > command line (`--settings`) > local > project > user. `settings.local.json` is read at the **git root** (since v2.1.211; in a worktree at the main checkout's root; outside git, or with the repo root at `$HOME`, in the start folder). Managed sources: server-managed, MDM domain `com.anthropic.claudecode`, then `/Library/Application Support/ClaudeCode/managed-settings.json` (+ `managed-settings.d/`); first source wins. File policy: "Claude Code merges `managed-settings.json` first, then every `*.json` file in the directory in alphabetical order"; a later file's single value replaces the earlier one; hidden and non-`.json` files are ignored. `disableAllHooks` also turns off a custom status line; `allowManagedHooksOnly` blocks non-managed hooks and narrows `statusLine` to managed settings. | settings, hooks, managed-settings docs |
| Status line cancellation (M1 T0, docs) | "If a new update triggers while your script is still running, Claude Code cancels the in-flight script." Debounced 300 ms. | statusline docs |

## Pitfalls seen

- A new folder shows Claude Code's trust dialog first; the default answer is "No, exit". The user answers it in the
  terminal; Stellwerk must not press keys for the user.
- Pressing Enter blindly at an unknown prompt can trigger setup dialogs of Claude Code (seen: auto mode setup).
  Stellwerk sends only what the user typed, pasted or dropped, never synthetic keystrokes (pause and resume end and
  start processes instead, M4).
- Harmless read-only commands (e.g. `date`) are allowed without a prompt, so not every tool call produces a
  `PermissionRequest`.

## Resulting design

- Resume (M4): `claude --resume <Claude session id> --settings <new json> [-- <prompt>]`, a new launch token per
  launch; never with `--session-id` (refused).
- History and restore (M5): a new row whose first launch is `claude --resume <id> --settings <new json>` (same launch
  path); not started when `claude agents --json` shows the id running elsewhere (a second process is allowed).
- Changes (M5): baseline and fresh snapshots as git trees in Stellwerk's own object folder (repo objects as
  alternate, a copy of the repo's index, attributes, filters, lazy fetch and split index off); nothing in the
  project changes in content. Own worktree: `git worktree add -b stellwerk/<name> <parent>/<repo>.worktrees/<name>
  HEAD`, then `--resume` from the new folder.
- Launch: `claude --session-id <uuid> --settings <generated json>` in the session's cwd, inside an embedded
  terminal view (SwiftTerm), with the user's login environment. The generated settings add report-only hooks (exec
  form) and the status line wrapper. Without a working bridge (no helper or socket) `claude` starts without
  `--settings` and the header says that no signals arrive.
- Hook bridge: a small helper in the app bundle forwards a reduced hook payload with the launch token and a
  monotonic stamp to the app over a local Unix socket. It never returns a decision.
- Status mapping (M1, `SessionStatusTracker`): running = `UserPromptSubmit`/`PreToolUse`/`PostToolUse`/`PreCompact`;
  waiting = `PermissionRequest`, `PreToolUse` with `AskUserQuestion`, `elicitation_dialog`; done = `Stop`, manual
  `PostCompact`, normal exit; error = `StopFailure` (not rate limit) or an exit with a nonzero code or a signal;
  limit = `StopFailure` `rate_limit` or a window at 100 %; paused = SIGTERM by Stellwerk's pause after the turn ended (M4). States hooks
  never report (Esc, a rejected permission) come from polling `claude agents --json`.
- Parsers for both payloads live in `StellwerkCore` (`HookEvent`, `StatusLineSnapshot`).

## M1 smoke run (2026-12-06)

Bundled release app (`tools/make-app.sh`) against Claude Code 2.1.337, driven by the developer.

| Check | Result |
|---|---|
| Open panel at launch, new folder | ok |
| Claude Code TUI usable in the embedded terminal (typing, dialogs, colours) | ok |
| Trust dialog answered by the user in the embedded terminal | ok |
| Status done -> running -> waiting (permission) -> running -> done | ok |
| Header: tokens, cost, session and week limit with reset time | ok |
| User's own status line still renders in the TUI | ok |
| Esc on a permission dialog: waiting -> done via `claude agents --json` | ok |
| `/clear`, then a prompt: running -> done | ok |
| `/exit`: done and "New Session" button | ok |
| `kill -KILL` of `claude`: header shows error, settings file removed | ok |
| New Session after an ended session starts a new terminal | ok after a fix (view identity per session) |

## M2 T0 (2026-12-06)

Claude Code 2.1.337 in a PTY with `TERM=xterm-256color`, `COLORTERM=truecolor` (as `LaunchCommand` sets them),
default permission mode, scratch folder; SwiftTerm 1.99.5 source read for keys and drag.

| Check | Result |
|---|---|
| Terminal title before the first prompt | OSC 0 `Claude Code`, then `✳ Claude Code` once the TUI is ready. |
| Title while busy / idle | Busy: `◐ <title>` and `◑ <title>` alternating about once per second; idle: `✳ <title>`. The first prompt's turn sets the task title (`Touch marker.txt`) within ~1 s; later prompts keep it. |
| Title after `/clear` | Back to `◐ Claude Code`, then `✳ Claude Code`; the next prompt sets a new title. |
| Title at exit | OSC 0 with an empty title. |
| OSC 8 | Hyperlinks (session link, docs links) arrive as OSC 8; not a title. |
| `CLAUDE_CODE_DISABLE_TERMINAL_TITLE` | Documented switch; with it no title arrives and Stellwerk keeps the folder name (expected, not a bug). |
| `PermissionRequest` payload | Carries `tool_name` and the full `tool_input` (plus `permission_suggestions`), no `tool_use_id`. |
| `AskUserQuestion` | `PreToolUse` with `tool_input.questions[0].question`, then **also a `PermissionRequest`** for `AskUserQuestion` with the same input. The wait must stay a question, not a permission. |
| Subagent tool input | Not recorded (the model did not call it); `description` per the tool schema. NotebookEdit uses `notebook_path` (tool schema). |
| `claude agents --json` with several sessions | Lists every running interactive session (7 at once, also foreign ones), one entry per `pid`; a call took 0.11-0.13 s. M1 verified that the entry's `pid` is the PTY child pid. |
| Keys with a focused terminal (SwiftTerm source) | `performKeyEquivalent` and `keyDown` hand only Command-modified keys to the main menu; F2, Ctrl+Tab and Option+Up are encoded and sent to the PTY unless AppKit offers them to the menu first. Bind Cmd+Shift+] / Cmd+Shift+[ and Cmd+Opt+Left/Right (always reach the menu); Ctrl+Tab and F2 are bound too and checked manually (M2 manual checks); rename with a focused terminal goes through the context menu. |
| Drag over a terminal (SwiftTerm source) | SwiftTerm's Mac terminal view registers no drag types. `SessionTerminalView` registers only `.fileURL`, so a text or session drop is not accepted by it and AppKit offers it to the nearest superview registered for the type (the SwiftUI host). A file drop is pasted with SwiftTerm's `pasteText` (bracketed when the app enabled bracketed paste, sanitized like a clipboard paste). Session drop checked manually (M2 manual checks). |
| File drop into a real `claude` (2.1.341, 2026-12-09) | At start Claude Code enables bracketed paste (`ESC[?2004h`), focus reporting (`?1004h`) and `?2031h`, no mouse tracking. A dropped screenshot path (plain, with spaces, `'`, `(`, `&`, a non-ASCII name; several files; the floating screenshot thumbnail) is pasted escaped and becomes an image attachment. Checked by the developer in the verify bundle. |
| Trust dialog | Default selection is "No, exit"; Enter on it exits with "Claude Code didn't start because this folder isn't trusted." |

## M3 T0 (2026-12-06)

Claude Code 2.1.337, interactive `claude` driven in a PTY with a minimal environment, and `claude -p --debug-file`.

| Question | Result | Evidence |
|---|---|---|
| Is a `CLAUDE.md` in a parent folder loaded for a session started in a new subfolder (`<root>/2026-12-06-test`)? | **Yes.** Claude Code walks the ancestors of the start folder; the marker sentence of `<root>/CLAUDE.md` was quoted in the subfolder session (interactive and `-p`). So a `CLAUDE.md` in the independent root applies to every independent session. | debug log `[CLAUDE.md]` lines, quoted marker |
| Does a new, never trusted folder show the trust dialog? | **Yes.** Options: "No, exit" (preselected, first) and "Yes, I trust this folder". | screen text |
| After trusting `<root>` once, does a new subfolder still ask? | **No.** Trust of a folder covers its subfolders, also ones created later. Stellwerk never answers it for the user; the settings hint tells the user to trust the independent root once. | screen text, subfolder created after trusting |
| Pitfall for probes | Claude Code does not load `CLAUDE.md` files inside a Claude Code session scratchpad (debug: "is in a session's scratchpad"); probes must use another temp folder. | debug log |
| macOS privacy prompts (Desktop, Documents, Downloads) for the ad hoc signed app | Appear only on a deliberate access, such as opening one of these folders in the folder browser; none on start, scan or the home listing (M3 manual checks). The scan skips these folders unless the main folder is inside one, and the home listing does not look into them. | - |

## M4 T0 (2026-12-07)

Claude Code 2.1.337, interactive `claude` (model haiku) driven in a PTY from a temp folder, hooks and status line
logged through a `--settings` file; `claude agents --json` polled every ~0.27 s; macOS 27.2 for the notification probe.

| Question | Result | Evidence |
|---|---|---|
| SIGTERM at idle, then `--resume <id> --settings <f>` | Exit 143, `SessionEnd` `other`. The resumed launch shows the history, fires `SessionStart` with `source=resume` and keeps the same `session_id` in hooks and status line. | event log, screen text |
| SIGTERM ~0.13 s after the `Stop` hook | The last answer is in the resumed history (nothing lost). | screen text of the resume |
| `--resume <id> --settings <f> "<prompt>"` | The prompt is submitted at once in interactive mode: `SessionStart` (`resume`), `UserPromptSubmit`, `Stop` without any input. `--resume <id> ... -- "<prompt>"` works the same. | event log |
| `--resume` of a `--session-id` session that ended before its first prompt | "No conversation found with session ID: <id>", exit 1, only a `SessionEnd` `other` hook, no `SessionStart`. | screen text, event log |
| `/clear`, a prompt, SIGTERM, `--resume <new id>` | Works; shows only the conversation after `/clear`. `--resume <old id>` shows only the conversation before `/clear`. | screen text |
| `/clear` without a prompt, SIGTERM, `--resume <new id>` | Starts (`SessionStart` `resume`), no error. | event log |
| `--resume` together with `--session-id` | Refused: "Error: --session-id with --continue or --resume also needs --fork-session.", exit 1, no hook. | screen text |
| SIGTERM while a permission dialog is open | Exit 143, `SessionEnd` `other`, the tool did not run; `--resume` works. | event log, file check |
| Status line of a resumed launch | `rate_limits` is missing until the first API response of that launch, then present as before. | status line log |
| A `Stop` hook that returns `{"decision":"block"}` once | Two `Stop` events per turn (`stop_hook_active` false, then true); the continuation is text only and fires **no hook** in between; the second `Stop` came 1.5-1.8 s after the first. `claude agents --json` reports `busy` through the whole continuation and `idle` only after the second `Stop`. So a pause must not end the process on the first `Stop` plus a fixed delay: it waits for an `idle` probe result that arrives after the last hook. | event log, probe samples |
| Notifications for an ad hoc signed bundle (`UNUserNotificationCenter`) | Inside a temp folder (`$TMPDIR`): refused at once without a prompt ("Notifications are not allowed for this application"). The same bundle in a normal folder: the system asks, after "Allow" the banner shows; after re-signing a rebuild whose source change was only a comment the permission stayed (`authorized`, no new prompt). Whether a rebuild with a changed binary keeps it is not confirmed. | probe app log, developer confirmed prompt and banner |
| Usage limit (`StopFailure` `rate_limit`, status line during a turn that hits the limit) | **Not checkable** without hitting a limit (roadmap backlog). | - |
| Dialog before a resume prompt of a very long session | **Not checkable** cheaply (needs a session above the context threshold); the auto resume launch shows any such dialog in the terminal and the user answers it. | - |

## M5 T0 (2026-12-07)

Claude Code 2.1.337 (model haiku) driven in a PTY from a temp folder, hooks logged through a `--settings` file;
git 2.54.0 (Apple, Command Line Tools) and 2.55.0. Snapshot = the Shared design of the M5 plan: temporary copy of the
repo's index, `GIT_OBJECT_DIRECTORY` in a private folder with the repo's objects as alternate, `add -A` and
`write-tree` with `GIT_ATTR_SOURCE=<empty tree>`, `GIT_ATTR_NOSYSTEM=1`, `GIT_NO_LAZY_FETCH=1`, `GIT_OPTIONAL_LOCKS=0`
and `core.fsmonitor/untrackedCache/splitIndex/autocrlf/safecrlf` off.

| Question | Result | Evidence |
|---|---|---|
| `--resume <id>` from a new sibling worktree (`git worktree add -b stellwerk/probe ../proj.worktrees/probe HEAD`) | Works: no trust dialog (the worktree of an already trusted repo), `SessionStart` `source=resume`, same `session_id`, hooks carry the worktree folder as `cwd`, the model knows the earlier turns. A later `--resume <id>` from the original folder works too. | event log, answer text |
| SIGTERM during a running Bash tool, then `--resume` | Exit 143, `SessionEnd`, no `Stop`; the resumed conversation contains the cut tool call as not finished (exit 137). | event log, answer text |
| SIGKILL of the process that owns `claude`'s PTY (an app crash) | `claude` ends within 4 s; no orphan keeps the session. | `ps` after the kill |
| `--resume <id>` while that id runs in another process | **Allowed**: both processes run (`SessionStart` `resume` twice); the second only shows a Remote Control notice. Stellwerk checks `claude agents --json` before a history resume or restore and does not start an id that runs elsewhere (developer decision 2026-12-07). | event log, screen text, `claude agents --json` |
| Tool names of file writes | `Write` (new and overwritten files), `Edit`, `NotebookEdit` as `PreToolUse` `tool_name`. `MultiEdit` does not exist in 2.1.337 (kept in the write list, harmless). A `Write` of a second new file asked for permission even in `acceptEdits`. | event log |
| Snapshot and diff on a repo with packs, linked worktree, `--shared` clone, split index, sha256 | No file inside the project folder or the git directory is created, deleted or changed in content; no `*.lock`. Freshening changes modification times of existing loose objects, the pack and `sharedindex.*` (accepted). sha256 works with the empty tree id from `git hash-object -t tree /dev/null`. | checksums and mtimes of every file before and after |
| Clean filter in `.gitattributes` / in `.git/info/attributes` | `.gitattributes` filter: not run (marker file not written). `info/attributes` filter: **runs** on `add -A` (marker written), so such repos get no snapshot. | marker file |
| Since start / since last commit | Untracked files at the start are part of the baseline; a file committed during the session shows since start, not since the last commit; ignored files never; `--numstat` marks binaries with `-`; a rename pairs only with both paths after `--` (new path alone shows as added). | numstat, name-status |
| Times | Snapshot of this repo (189 tracked files, 0.7 GB ignored `.build`): 0.04 s; repo with 60,000 tracked files: 0.14 s; its numstat diff 0.02 s; snapshot folder after five snapshots of small edits: 120 KB. `git worktree add`: 0.06 s here, 3 s for 60,000 files. | `time` |
| git messages | Localized by the user's locale (German here); Stellwerk shows stderr as is and never decides by message text, only by exit status and plumbing output. | `worktree add` failure output |

## Clear history T1 (2026-12-08)

Claude Code 2.1.340 driven in a PTY from a temp folder, hooks (`SessionStart`, `SessionEnd`, `UserPromptSubmit`,
`Stop`) logged with arrival times through a `--settings` file, OSC 0/2 titles logged with times. Sequence: prompt,
`/clear`, a prompt 0.2 s later, `/resume` of the first conversation in the picker, a prompt, `/exit`.

| Question | Result | Evidence |
|---|---|---|
| Can a new task title arrive before `SessionEnd` `clear`? | **No.** `SessionEnd` `clear` (old id) came 0.46 s after `/clear` was sent, `SessionStart` `clear` (new id) 0.05 s later; the title went to generic `Claude Code` between them and the next prompt's title (`Two`) came 1.6 s after `SessionEnd`, after its `UserPromptSubmit`. The kept title at `SessionEnd` is the cleared conversation's. | event and title log |
| In-TUI `/resume` after `/clear` | `SessionEnd` `reason=resume` with the current (post-clear) id, then `SessionStart` `source=resume` with the picked old id, same process; the title goes back to the old conversation's (`One`). Prompts then run under the old id. So `/resume` leaves a conversation the same way `/clear` does, with another reason. | event and title log |

## Design view T1 (2026-12-08)

Probe run with the developer on 2026-12-09 (plan 2026-12-08-design-view). One Swift file compiled with `swiftc`
(no bundle, no own signature), an NSWindow with a WKWebView on `WKWebsiteDataStore(forIdentifier:)`, a navigation
delegate logging scheme and host, popups in a child window. WebKit on macOS 27.2, a public Claude Design artifact
owned by the developer. Persistence was checked with this script probe; a bundled probe was not needed.

| Check | Result |
|---|---|
| Public artifact, signed out | Renders completely (pages, navigation, interaction). A bar at the bottom offers "Sign in to see this artifact's data". |
| Sign-in offer | Google, Apple, e-mail. |
| E-mail code sign-in | Works inside the web view, same window (main frame `claude.ai`, link navigation), no popup; an hCaptcha subframe appears. The bar disappears afterwards. |
| Google, Apple, SSO | Not tested: the developer's account signs in by e-mail only. They are not offered inside the view (they need other main frame hosts, which open in the browser). |
| Persistence | Still signed in after quitting and starting the probe again, also without a bundle id. |
| Store on disk | `~/Library/WebKit/<bundle id or process name>/WebsiteDataStore/<uuid>`. |
| `remove(forIdentifier:)` before any web view existed in the process | Crashes the process inside WebKit (`removeDataStoreWithIdentifierImpl` -> `RunLoop::dispatch`, SIGSEGV). |
| `remove(forIdentifier:)` after one web view (non-persistent store) was created and released | `ok`, the store folder is gone, the next start is signed out. Removing a store that does not exist also returns `ok`. |

Hosts seen by the navigation delegate (main frame and subframes; subresources not recorded):

- Main frame: `https://claude.ai` only (load, sign-in).
- Subframes: `https://<uuid>.frame.claudeusercontent.com` (the artifact sandbox), `about:` frames (many, created by
  the artifact renderer), `https://newassets.hcaptcha.com` (sign-in captcha).
- No new-window requests.

Navigation rules for `DesignNavigationPolicy`:

- Main frame: allow `https` with host exactly `claude.ai`; any other https host -> open externally and cancel;
  other schemes -> cancel. The e-mail code sign-in never leaves claude.ai; Google, Apple or SSO flows that need
  another host open in the browser and are not offered inside the view (developer decision 2026-12-09).
- Subframes: allow https (any host: sandbox frames, captcha) and `about:`; cancel every other scheme.
- New-window requests: https -> open externally; else cancel.

Pitfall for the app: initialize WebKit (create and release one web view on a non-persistent store) before calling
`remove(forIdentifier:)` when no design window was opened in this run, else the app crashes.

## Recorded payloads (M2)

Recorded 2026-12-06 with Claude Code 2.1.337, paths and ids anonymized.

**PreToolUse Bash**

```json
{"session_id":"00000007-0000-4000-8000-000000000007","transcript_path":"/Users/example/.claude/projects/-Users-example-demo/00000007-0000-4000-8000-000000000007.jsonl","cwd":"/Users/example/demo","scratchpad_dir":"/tmp/example-scratchpad","prompt_id":"00000008-0000-4000-8000-000000000008","permission_mode":"default","effort":{"level":"medium"},"hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"touch marker.txt","description":"Create empty marker.txt in the current directory"},"tool_use_id":"toolu_00000004"}
```

**PermissionRequest Bash**

```json
{"session_id":"00000007-0000-4000-8000-000000000007","transcript_path":"/Users/example/.claude/projects/-Users-example-demo/00000007-0000-4000-8000-000000000007.jsonl","cwd":"/Users/example/demo","scratchpad_dir":"/tmp/example-scratchpad","prompt_id":"00000008-0000-4000-8000-000000000008","permission_mode":"default","effort":{"level":"medium"},"hook_event_name":"PermissionRequest","tool_name":"Bash","tool_input":{"command":"touch marker.txt","description":"Create empty marker.txt in the current directory"},"permission_suggestions":[{"type":"addDirectories","directories":["/Users/example/demo"],"destination":"session"},{"type":"setMode","mode":"acceptEdits","destination":"session"}]}
```

**PreToolUse AskUserQuestion**

```json
{"session_id":"00000007-0000-4000-8000-000000000007","transcript_path":"/Users/example/.claude/projects/-Users-example-demo/00000007-0000-4000-8000-000000000007.jsonl","cwd":"/Users/example/demo","scratchpad_dir":"/tmp/example-scratchpad","prompt_id":"00000008-0000-4000-8000-000000000008","permission_mode":"default","effort":{"level":"medium"},"hook_event_name":"PreToolUse","tool_name":"AskUserQuestion","tool_input":{"questions":[{"question":"Möchtest du lieber Tee oder Kaffee?","header":"Getränk","options":[{"label":"Tee","description":"Du bevorzugst Tee."},{"label":"Kaffee","description":"Du bevorzugst Kaffee."}],"multiSelect":false}]},"tool_use_id":"toolu_00000006"}
```

**PermissionRequest AskUserQuestion**

```json
{"session_id":"00000007-0000-4000-8000-000000000007","transcript_path":"/Users/example/.claude/projects/-Users-example-demo/00000007-0000-4000-8000-000000000007.jsonl","cwd":"/Users/example/demo","scratchpad_dir":"/tmp/example-scratchpad","prompt_id":"00000008-0000-4000-8000-000000000008","permission_mode":"default","effort":{"level":"medium"},"hook_event_name":"PermissionRequest","tool_name":"AskUserQuestion","tool_input":{"questions":[{"question":"Möchtest du lieber Tee oder Kaffee?","header":"Getränk","options":[{"label":"Tee","description":"Du bevorzugst Tee."},{"label":"Kaffee","description":"Du bevorzugst Kaffee."}],"multiSelect":false}]}}
```

## Recorded payloads (M1)

Recorded 2026-12-05 with Claude Code 2.1.337, paths and ids anonymized, `tool_response` shortened.

**UserPromptSubmit**

```json
{"session_id":"00000005-0000-4000-8000-000000000005","cwd":"/Users/example/demo","permission_mode":"default","hook_event_name":"UserPromptSubmit","prompt":"Run exactly this bash command and nothing else: mkdir -p out && touch out/marker.txt"}
```

**StopFailure** (provoked with a model id that does not exist)

```json
{"session_id":"00000006-0000-4000-8000-000000000006","cwd":"/Users/example/demo","effort":{"level":"high"},"hook_event_name":"StopFailure","error":"model_not_found","last_assistant_message":"There's an issue with the selected model (claude-nonexistent-9). It may not exist or you may not have access to it. Run --model to pick a different model."}
```

**PreToolUse Bash**

```json
{"session_id":"00000001-0000-4000-8000-000000000001","cwd":"/Users/example/demo","permission_mode":"auto","effort":{"level":"medium"},"hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"mkdir -p out && touch out/marker.txt","description":"Create out directory and marker.txt file"},"tool_use_id":"toolu_00000002"}
```

**PostToolUse Bash**

```json
{"session_id":"00000001-0000-4000-8000-000000000001","cwd":"/Users/example/demo","permission_mode":"auto","effort":{"level":"medium"},"hook_event_name":"PostToolUse","tool_name":"Bash","tool_input":{"command":"mkdir -p out && touch out/marker.txt","description":"Create out directory and marker.txt file"},"tool_response":{"stdout":"","stderr":"","interrupted":false},"tool_use_id":"toolu_00000002","duration_ms":180}
```

**PostToolUseFailure**

```json
{"session_id":"00000001-0000-4000-8000-000000000001","cwd":"/Users/example/demo","permission_mode":"auto","effort":{"level":"medium"},"hook_event_name":"PostToolUseFailure","tool_name":"Read","tool_input":{"file_path":"/Users/example/demo/does-not-exist.txt"},"tool_use_id":"toolu_00000003","error":"File does not exist. Note: your current working directory is /Users/example/demo.","is_interrupt":false,"duration_ms":6}
```

**SessionEnd clear**

```json
{"session_id":"00000001-0000-4000-8000-000000000001","cwd":"/Users/example/demo","hook_event_name":"SessionEnd","reason":"clear"}
```

**SessionStart clear**

```json
{"session_id":"00000004-0000-4000-8000-000000000004","cwd":"/Users/example/demo","hook_event_name":"SessionStart","source":"clear"}
```

**PreCompact**

```json
{"session_id":"00000004-0000-4000-8000-000000000004","cwd":"/Users/example/demo","hook_event_name":"PreCompact","trigger":"manual","custom_instructions":null}
```

**SessionStart compact**

```json
{"session_id":"00000004-0000-4000-8000-000000000004","cwd":"/Users/example/demo","hook_event_name":"SessionStart","source":"compact","model":"claude-haiku-5-5"}
```

**PostCompact**

```json
{"session_id":"00000004-0000-4000-8000-000000000004","cwd":"/Users/example/demo","hook_event_name":"PostCompact","trigger":"manual","compact_summary":"<analysis>\nThe conversation is short. The user cleared the s..."}
```


## M2 manual checks (2026-12-06)

Bundled app (`tools/make-app.sh`) against Claude Code 2.1.337, run by the developer. The rest of the M2 checklist
is covered by `StellwerkAppTests` (app level and end to end with a stub `claude`).

| Check | Result |
|---|---|
| A session dropped on a terminal types nothing; in side by side it becomes a column | ok |
| Ctrl+Tab and F2 with a focused terminal | ok |
| Dividers usable; every terminal renders and takes input after switching arrangements | ok |
| 8 busy sessions side by side | ok (CPU and memory not recorded) |
| Real Claude Code title becomes the session name | ok |

## M3 manual checks (2026-12-07)

Bundled app (`tools/make-app.sh`), run by the developer. The rest is covered by `StellwerkCoreTests` and
`StellwerkAppTests`.

| Check | Result |
|---|---|
| Start screen without sessions; main folder card picks the main folder and detected groups appear | ok |
| Settings: detected groups with repo counts, Rescan, switch to manual and back without duplicates, Cancel discards | ok |
| New project (Cmd+O): folder browser with branches, "Other folder..." selects only, group choice, start as tab and beside | ok |
| Plus menu: known projects recently used first, start in the shown group, remove from list | ok |
| Independent session (Cmd+N): folder `<date>-<slug>` under the root, Independent section, trust dialog once | ok |
| Token and dollar switches in header, sidebar and overview | ok |
| Cmd+O, Cmd+N, Cmd+, with a focused terminal; disabled while a sheet is open | ok |
| Folder groups: rename yes, dissolve no; manual groups still dissolvable | ok |
| Restart keeps settings, main folder, known projects and groups | ok |
| macOS privacy prompts | only on a deliberate access to a protected folder, never on start or scan |

## M4 manual checks (2026-12-07)

Bundled app (`tools/make-app.sh`), run by the developer. The rest is covered by `StellwerkCoreTests` and
`StellwerkAppTests`.

| Check | Result |
|---|---|
| Notification permission | The permission belongs to the bundle id, not the bundle path: the system prompt was shown for a bundle launched by an agent's 5 s start check (`.build/t3-app`) and vanished unanswered when that bundle was killed; from then on every Stellwerk bundle was "denied" and asked no more. The system log showed waiting and done notifications delivered with `authorizationStatus: Denied`, `alertStyle: none`. After turning notifications on in System Settings: ok. Do not start bundles for smoke checks while a notification prompt matters; the settings hint ("turned off in System Settings") is the user's way back. |
| Dock badge | Needs the badge permission (macOS 14+): empty until `.badge` was requested and "Badges" was on; then counts waiting sessions and clears: ok |
| Waiting list: two sessions in different groups, oldest first, reason, Open, "Open in terminal", rail count, zero state | ok |
| Notifications in the background: waits for you (removed after answering), is done with duration, click opens the session, switched-off kind silent, sound switch, nothing while active | ok |
| Pause during a real turn ("pausing after this turn", then paused), Don't pause, pause while idle, Resume with history, Pause all / Resume all | ok |
| Resume after `/exit` and after a killed process; `/clear` without prompt then `/exit` -> Restart | ok |
| No keystroke typed by Stellwerk | ok |
| Usage limit | not checkable without a real limit (roadmap backlog); covered by app tests with status line fixtures |
| Notification permission after a rebuild with a changed binary | ok with the Developer ID build: kept across the update from 0.1.0 (1) to 0.1.1 (2), no new prompt (M6 manual checks, 5b) |

## M5 manual checks (2026-12-07)

Bundled app (`tools/make-app.sh`), run by the developer with Claude Code 2.1.337 and git 2.55.0. The rest is covered
by `StellwerkCoreTests` and `StellwerkAppTests`.

| Check | Result |
|---|---|
| Close a real session with a prompt; it shows in the history with its last line; Resume continues the conversation | ok |
| Quit with three sessions (one in a group with a user name), restart, Restore all: group and name kept | ok |
| Restore offer: Select... and Discard; sessions not taken go to the history | ok |
| Force quit (crash) with open sessions, restart: the sessions are offered | ok |
| Changes of a real session in a repo: header totals, Cmd+D, since session start and since last commit, Open in editor | ok |
| Two real sessions writing in one repo: the warning bar in both and the sidebar mark only after both wrote; dismiss hides it | ok (throwaway repo) |
| Create own worktree: `<repo>.worktrees/<name>` on `stellwerk/<name>`, the session continues there with its conversation, new baseline, warning gone | ok (no trust dialog) |

## M6 manual checks (2026-12-07)

Developer ID signed and notarized test builds (`tools/release.sh --notarize --test-build`) on macOS 27.2.1 with
Claude Code 2.1.339 and git 2.55.0, run by the developer. Before the first start every other Stellwerk bundle was
unregistered (`lsregister -u`) and Stellwerk's entry was removed in System Settings > Notifications; all notification
kinds were on in Stellwerk's settings.

| Build | Version | Commit | Tree |
|---|---|---|---|
| N | 0.1.0 (1) | `71cae226423b7c291a6ba98e0bcb00c20a00fefd` | `c6d488610a921a8a51e2336560743dceee4a1f27` |
| N+1 | 0.1.1 (2) | `71a04481bb39651e820bc5c9176ccb83ec87a5e1` | `069e933592eb3bff6f07cb1b1852bff1dfc46008` |

Both: notarization Accepted, ticket stapled, `stapler validate` ok, `spctl -a -t exec -vv` says
`source=Notarized Developer ID`. The main executables of N and N+1 differ (`shasum -a 256`).

| Check | Result |
|---|---|
| 5a: ZIP with the quarantine attribute, unpacked by a Finder double click | ok: app, main executable and `Contents/Helpers/stellwerk-bridge` carry `com.apple.quarantine` |
| 5a: first start from the download folder | ok: Gatekeeper dialog, app ran translocated (`AppTranslocation/...`), notification prompt shown and allowed; hooks, status line and a done notification work; open sessions restored with `--resume` |
| 5a: `DYLD_*` in the environment of the `claude` children | none (environment of every child read with `ps eww`) |
| 5a: moved to Applications, started | ok: no Gatekeeper dialog, no notification prompt, runs from `/Applications`; hooks and status line work, no `DYLD_*` in the children |
| 5b: N+1 unpacked the same way, replaced the app in Applications, started | ok: Gatekeeper dialog once for the new quarantined copy, no notification prompt, permission kept, done notification delivered; sessions, hooks and status line work |
| 5c: usage limit (`StopFailure` with `rate_limit`, row shows limit status and reset time) | not checkable: no 5-hour or weekly limit was hit before the merge; covered by app tests with status line fixtures |
| German UI read with the app in German | ok (developer confirmed the terminology) |
| VoiceOver and Full Keyboard Access walks | not run: moved to the roadmap backlog by developer decision; labels, keyboard paths and contrast are covered by tests |

## Terminal tint probe (2026-12-09)

Claude Code 2.1.340, interactive `claude` driven in a PTY (120x40) with `TERM=xterm-256color`, `COLORTERM=truecolor`
(as `LaunchCommand` sets them), in a fresh trusted probe folder, active theme: dark (the user's configured theme).
Run: welcome screen, trust dialog, one prompt that edits a file and answers in one sentence, `/exit`. Two runs, the
driver ready to answer OSC 11 with `0F1115` and with white.

- Claude Code sent no OSC 10/11 query and drew the same colours in both runs: its colours do not depend on the
  terminal background, so a tinted background changes nothing in its output.
- Every colour is 24 bit (`38;2` / `48;2`); no indexed or basic ANSI colours appeared. Text without SGR uses the
  terminal's default foreground (`Theme.Hex.text`).

| SGR | RGB | Role | Where |
|---|---|---|---|
| `38;2;153;153;153` | `999999` | text | hints, footer, "Security guide", tool result lines |
| `38;2;136;136;136` | `888888` | border | horizontal rules around the input box |
| `38;2;255;193;7` | `FFC107` | border | rule of the trust dialog |
| `38;2;215;119;87` | `D77757` | text | logo, accents |
| `38;2;235;159;127`, `228;144;112`, `223;134;102`, `220;129;97`, `218;124;92`, `230;149;117`, `233;154;122` | `EB9F7F` ... `DA7C5C` | text | spinner word (animated shades) |
| `38;2;177;185;249` | `B1B9F9` | text | prompt marker `>` and mode line |
| `38;2;78;186;101` | `4EBA65` | text | status words (`/rc`, ok) |
| `38;2;255;255;255` | `FFFFFF` | text | the submitted prompt |
| `38;2;158;158;158` ... `193;193;193` | `9E9E9E` ... `C1C1C1` | text | "thinking" shimmer |
| `2` (dim) | default foreground at 50 % | dim text | "Try ..." placeholder in the empty input box |
| `48;2;55;55;55` | `373737` | background block | row of the submitted prompt (not tinted) |
| `48;2;0;0;0` | `000000` | background block | logo cells (not tinted) |

Not seen in this run: the diff colours of an edit (the edit was shown collapsed in auto mode). They are background
blocks drawn by Claude Code and stay untinted. Consequence for the tint: the weakest text colour is `999999`
(6.6:1 on `0F1115`); at a white tint of 15 % (`333538`) it falls to about 4.3:1, so the maximum strength must stay
below that point (ContrastTests decide it).

## Session usage from transcripts (2026-12-09)

Claude Code 2.1.340 (model haiku) driven in a PTY from a temp folder, status line JSON and hooks (`SessionStart`,
`SubagentStart`, `SubagentStop`, `Stop`, `PreCompact`, `PostCompact`, `SessionEnd`) logged through a `--settings`
file. Probe 1: one prompt with an Agent call. Probe 2: an Agent call whose subagent runs `sleep 20`, `/compact`,
`/exit`, then `--resume <id>`, a prompt, `/clear`, a prompt.

| Question | Result |
|---|---|
| Status line token fields | `context_window.total_input_tokens` / `total_output_tokens` are the most recent main-context API response (input incl. cache; docs agree), not usage. They never contain subagents. |
| Status line cost | `cost.total_cost_usd` includes subagents and internal helper agents: at exit it equals the `cost-state` transcript record, whose `modelUsage` cache creation 65892 = main 32646 + subagent 32434 + about 800 from internal agents. |
| Where usage lives | Main transcript at `transcript_path` (status line and every hook; under the Claude config dir, which is not always `~/.claude`). Each subagent: `<transcript path without .jsonl>/subagents/agent-<agent id>.jsonl` plus `agent-<agent id>.meta.json`; also `SubagentStop` `agent_transcript_path`. |
| Entry shape | One compact JSON object per line (`"type":"assistant"`). Assistant entries carry `message.id`, `message.model`, `message.usage` (`input_tokens`, `cache_creation_input_tokens`, `cache_read_input_tokens`, `output_tokens`). The same `message.id` appears up to twice, with identical usage in every case seen. Many other entry types (`user`, `system`, `attachment`, `api-request*`, `cost-state`, ...). |
| Subagent file while it runs | Written and growing before `SubagentStop` (watched every second during the `sleep 20`). |
| Subagent turns in the main file | None: the main file had no `isSidechain` entries; the subagent file has them. |
| Internal agents | `SubagentStop` with `agent_type` "" (several per session); their `agent_transcript_path` does not exist. Counted in the cost only. |
| `/compact` | Writes a `system` `compact_boundary` entry and a `user` entry with `isCompactSummary`; no assistant entry with usage. Compaction is counted in the cost only. |
| `--resume <id>` | Same `transcript_path`, old content kept; the first status line's cost continues from the old value. `SessionStart` `source=resume`. |
| `/clear` | New session id and new `transcript_path`; the cost restarts at 0. `SessionStart` `source=clear`. |
| Foreground subagent | Not reproducible in the test environment: every Agent call ran with `requestShape: background` (`.meta.json`), also when `run_in_background: false` was asked. File layout as above. |

Consequence: the header token figure is the sum of all assistant usages (each `message.id` once) of the main
transcript and its `subagents/agent-*.jsonl` files; the cost stays the status line value. Nested subagents were
not probed.

## Subagents (T0, 2026-12-10)

Claude Code 2.1.341, macOS 27.2. A pty-driven interactive run with a `--settings` file that logged every hook
payload (`SessionStart`, `UserPromptSubmit`, `PreToolUse`, `PermissionRequest`, `PostToolUse`, `PostToolUseFailure`,
`Notification`, `Stop`, `StopFailure`, `SessionEnd`, `SubagentStart`, `SubagentStop`, all with an empty matcher);
`claude agents --json` sampled every 0.5 s. Prompt: launch one background `general-purpose` subagent that runs
`sleep 30`, reply "started" without waiting. A second run sent `/clear` 12 s after the prompt. A third run killed the
PTY parent with SIGKILL.

| Question | Result | Evidence |
|---|---|---|
| Order around a background subagent | `PreToolUse Agent`, `SubagentStart` (`agent_id`, `agent_type` "general-purpose"), `PostToolUse Agent`, then the main `Stop` 0.7 s later while the subagent runs on. | event log, run 1 |
| Tool hooks inside a subagent | Carry `agent_id` and `agent_type` (`PreToolUse`/`PostToolUse` `Bash`, `ToolSearch`, `Monitor`, `SubagentHandback`). Without them a background subagent's tool hook after the main `Stop` is indistinguishable from a main turn. | event log, run 1 |
| `SubagentStop` | Fires when the subagent's own turn ends, also when it only waits on its own background shell/monitor; it gets a new `SubagentStart` with the same `agent_id` when that monitor fires (18 s stop, 42 s start again, 44 s final stop). | event log, run 1 |
| Internal agents | `SubagentStop` with `agent_type` "" and no `SubagentStart`, about 1 s after each main `Stop`. | event log, runs 1 and 2 |
| `background_tasks` | `Stop` and `SubagentStop` carry `background_tasks`: `[{id, type: subagent / shell / monitor, status: running, description, agent_type?, command?}]`, the tasks still running at that moment. The final `Stop` after everything ended had `[]`. Not present on other events. | event log, run 1 |
| Task notifications | A finished background task re-enters the main session as a `UserPromptSubmit` whose `prompt` is a `<task-notification>` or `<agent-message ...>` text (no typed input), followed by a normal turn and `Stop`. | event log, run 1 |
| `claude agents --json` meanwhile | `busy` from the prompt until every background task had ended (7.8 s to 46.7 s), also between the main `Stop` and the end of the subagent and while only the subagent's shell and monitor ran; then `idle`. | probe samples, run 1 |
| Esc with a background subagent | Not measured. Stellwerk relies on the next `Stop`/`SubagentStop` task list, `SessionEnd` and an `idle` probe after the last hook to clear it. | - |
| `/clear` with a background subagent | Not reproduced: the subagent finished in 4 s before the `/clear`. `/clear` gave `SessionEnd` `clear` and `SessionStart` `clear` as before. | event log, run 2 |
| PTY parent killed (SIGKILL) | The `claude` child (session leader of the PTY) was gone within 4 s: it does not outlive a crashed parent. | `ps`, run 3 |

Consequence for Stellwerk: a session is working while its status is `running`, while the last `background_tasks` of
`Stop`/`SubagentStop` lists a running `subagent` (a `SubagentStart` adds one until the next list), or while the
probe reports `busy`. Subagent tool hooks (`agent_id` set) must not turn a `done` session into `running`; their
permission requests still wait. `SessionEnd`, `SessionStart` `clear`/`resume` and the process exit clear the running
subagents; an `idle` probe result after the last hook clears them too.

Recorded payloads (paths anonymized, `scratchpad_dir`, `prompt_id` and `effort` left out; the last `Stop`'s
`last_assistant_message` was German prose and is replaced by a short English text):

```json
{"session_id":"1ba30e8d-2fe8-471f-ad11-6594c1ce6396","transcript_path":"/Users/me/.claude/projects/-tmp-probe/1ba30e8d-2fe8-471f-ad11-6594c1ce6396.jsonl","cwd":"/tmp/probe","prompt_id":"b07b7100-d3a9-4375-acdc-06d920ec9114","agent_id":"a6445490118c0b50a","agent_type":"general-purpose","hook_event_name":"SubagentStart"}
{"session_id":"1ba30e8d-2fe8-471f-ad11-6594c1ce6396","transcript_path":"/Users/me/.claude/projects/-tmp-probe/1ba30e8d-2fe8-471f-ad11-6594c1ce6396.jsonl","cwd":"/tmp/probe","permission_mode":"auto","agent_id":"a655479dc09df01b7","agent_type":"","hook_event_name":"SubagentStop","stop_hook_active":false,"agent_transcript_path":"/Users/me/.claude/projects/-tmp-probe/1ba30e8d-2fe8-471f-ad11-6594c1ce6396/subagents/agent-a655479dc09df01b7.jsonl","last_assistant_message":"is it finished yet?","background_tasks":[{"id":"a6445490118c0b50a","type":"subagent","status":"running","description":"Sleep 30 then finish","agent_type":"general-purpose"}],"session_crons":[]}
{"session_id":"1ba30e8d-2fe8-471f-ad11-6594c1ce6396","transcript_path":"/Users/me/.claude/projects/-tmp-probe/1ba30e8d-2fe8-471f-ad11-6594c1ce6396.jsonl","cwd":"/tmp/probe","permission_mode":"auto","agent_id":"a6445490118c0b50a","agent_type":"general-purpose","hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"sleep 30","description":"Wait 30 seconds in background","run_in_background":true},"tool_use_id":"toolu_012FnSu5TFkd11AvxvF7XCr9"}
{"session_id":"1ba30e8d-2fe8-471f-ad11-6594c1ce6396","transcript_path":"/Users/me/.claude/projects/-tmp-probe/1ba30e8d-2fe8-471f-ad11-6594c1ce6396.jsonl","cwd":"/tmp/probe","permission_mode":"auto","agent_id":"a6445490118c0b50a","agent_type":"general-purpose","hook_event_name":"SubagentStop","stop_hook_active":false,"agent_transcript_path":"/Users/me/.claude/projects/-tmp-probe/1ba30e8d-2fe8-471f-ad11-6594c1ce6396/subagents/agent-a6445490118c0b50a.jsonl","last_assistant_message":"Waiting for the background sleep to finish.","background_tasks":[{"id":"a6445490118c0b50a","type":"subagent","status":"running","description":"Sleep 30 then finish","agent_type":"general-purpose"},{"id":"bwc2oywbg","type":"shell","status":"running","description":"Wait 30 seconds in background","command":"sleep 30"},{"id":"b4uj7rruf","type":"monitor","status":"running","description":"wait for background sleep 30 to exit","command":"until ! pgrep -qf \"^sleep 30$\"; do sleep 1; done; echo \"sleep 30 finished\""}],"session_crons":[]}
{"session_id":"1ba30e8d-2fe8-471f-ad11-6594c1ce6396","transcript_path":"/Users/me/.claude/projects/-tmp-probe/1ba30e8d-2fe8-471f-ad11-6594c1ce6396.jsonl","cwd":"/tmp/probe","permission_mode":"auto","hook_event_name":"Stop","stop_hook_active":false,"last_assistant_message":"started","background_tasks":[{"id":"a6445490118c0b50a","type":"subagent","status":"running","description":"Sleep 30 then finish","agent_type":"general-purpose"}],"session_crons":[]}
{"session_id":"1ba30e8d-2fe8-471f-ad11-6594c1ce6396","transcript_path":"/Users/me/.claude/projects/-tmp-probe/1ba30e8d-2fe8-471f-ad11-6594c1ce6396.jsonl","cwd":"/tmp/probe","permission_mode":"auto","hook_event_name":"Stop","stop_hook_active":false,"last_assistant_message":"The subagent finished.","background_tasks":[],"session_crons":[]}
```
