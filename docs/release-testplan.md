# Release test plan

Manual checks a release candidate must pass before it is published. Automated coverage (`node .claude/verify.js`:
`StellwerkCoreTests`, `StellwerkAppTests`, contrast, localization and source scans) is a precondition, not listed here.
Details and history of each check: [m0-spike.md](m0-spike.md) (M1-M6 manual check tables).

Run against the notarized ZIP from `tools/release.sh --notarize`, unpacked from a quarantined download, with every
other Stellwerk bundle unregistered (`lsregister -u`). Record date, macOS, Claude Code and git version.

Status legend: **ran/ok**, **ran/failed**, **not checkable** (with the reason), **not run** (last result named).

## Release gate

Ticked only when the run on the final release build covered the section (status per check in the tables below).

- [x] Distribution and system integration checks ran on the notarized release ZIP
- [x] M1-M6 checks ran or are listed as not run with their last result
- [x] The source URL in README and `THIRD_PARTY_NOTICES.md` resolves to the public repository with the release source
  (`git rev-parse <tag>^{commit}` equals the record's `commit=`; after `git fetch https://github.com/RenNagasaki/Stellwerk
  refs/tags/<tag>`, `git rev-parse FETCH_HEAD^{commit}` equals the record's `commit=` too; releases up to 0.2.1 have
  snapshot tags whose tree equals the record's `snapshot_tree=`)
- [x] README install sentence matches the release (Developer ID signed and notarized)

## Last run

2026-12-07, notarized test builds 0.1.0 (1) and 0.1.1 (2), macOS 27.2.1, Claude Code 2.1.339, git 2.55.0.
The final release build with the public source URL has not been made yet.
2026-12-10/11, ad hoc signed release build 0.1.0 (3) of 57bdcda: M5 history, M7 design view, tab drag and automatic
restore checks (not yet the Developer ID, Gatekeeper and distribution checks).
2026-12-11, notarized release build 0.1.0 (3), commit 7e0ca83, macOS 27.2.1, Claude Code 2.1.345, git 2.55.0:
distribution checks and the Developer ID design view check. Tag `v0.1.0` = 7e0ca83; the GitHub tag tree equals the record's `snapshot_tree` (2026-12-11).
2026-12-16, notarized release build 0.2.0 (4), commit 73054fa, macOS 27.2.1, Claude Code 2.1.350, git 2.55.0:
distribution checks (update over 0.1.0 (3)), waiting pulse (M8) and sidebar status sort (M8).
2026-12-17, notarized release build 0.2.1 (5), commit 9fcf9d9, macOS 27.2.1, Claude Code 2.1.351, git 2.55.0:
distribution checks (update over 0.2.0 (4)) and the layout fix checks (tab bar height, changes view diff). Tag `v0.2.1` = 9fcf9d9; the GitHub tag tree equals the record's `snapshot_tree` (2026-12-17).

## Distribution and system integration

| Check | Status |
|---|---|
| Quarantined ZIP unpacked by Finder: app, main executable and `stellwerk-bridge` carry the quarantine attribute | ran/ok 2026-12-17 (notarized 0.2.1 (5)) |
| First start from the download folder (translocated): Gatekeeper dialog, notification prompt, hooks and status line work | ran/ok 2026-12-17 (notarized 0.2.1 (5)) |
| Start from Applications: no Gatekeeper dialog, hooks and status line work | ran/ok 2026-12-17 (notarized 0.2.1 (5)) |
| No `DYLD_*` variables in the environment of the `claude` children | ran/ok 2026-12-17 (notarized 0.2.1 (5)) |
| Update over an installed build (higher `CFBundleVersion`, changed binary): notification permission kept, no new prompt | ran/ok 2026-12-17 (notarized 0.2.1 (5)) |
| Usage limit: `StopFailure` with `rate_limit` arrives, row shows the limit status and reset time | not checkable (no limit hit) |

## One session (M1)

| Check | Status |
|---|---|
| Claude Code TUI usable in the embedded terminal (typing, dialogs, colours), trust dialog answered in the terminal | not run (ok 2026-12-06) |
| Status done -> running -> waiting (permission) -> running -> done | ran/ok (running and done); full cycle ok 2026-12-06 |
| Header: cost, session and week limit with reset time; user's own status line still renders | ran/ok |
| Header tokens include subagents: a session with a (background) subagent grows while it runs; tooltip shows main, subagents (count), input, output, cache write, cache read, context fill, in tabs and side by side (side by side failed first: the pane header's activity tooltip covered it; fixed) | ran/ok |
| Esc on a permission dialog: waiting -> done | not run (ok 2026-12-06) |
| `/clear` then a prompt; `/exit` shows "New Session"; `kill -KILL` of `claude` shows error | not run (ok 2026-12-06) |

## Many sessions (M2)

| Check | Status |
|---|---|
| A session dropped on a terminal types nothing; in side by side it becomes a column | not run (ok 2026-12-06) |
| Ctrl+Tab and F2 with a focused terminal; dividers usable; terminals render after switching arrangements | not run (ok 2026-12-06) |
| 8 busy sessions side by side | not run (ok 2026-12-06) |
| Claude Code's title becomes the session name | not run (ok 2026-12-06) |
| Group colour tint at the safe strength (11 %) with each palette colour and one custom colour: Claude Code's own TUI (dim hint, spinner, input box rules) stays readable, the pane header stays distinct, padding and selected tab are tinted like the terminal (Tabs and Side by side); above 11 % Settings shows the readability warning; slider applies on Save; custom colour panel drag is smooth, a click anywhere in Stellwerk closes it and stops changes, it rebinds for another group | ok 2026-12-09 (developer, verify bundle) |

## Projects and settings (M3)

| Check | Status |
|---|---|
| Start screen, main folder, detected groups, Rescan, manual groups | not run (ok 2026-12-07) |
| New project (Cmd+O), plus menu with known projects, independent session (Cmd+N) | not run (ok 2026-12-07) |
| Cmd+O, Cmd+N, Cmd+, with a focused terminal; disabled while a sheet is open | not run (ok 2026-12-07) |
| Restart keeps settings, main folder, known projects and groups | not run (ok 2026-12-07) |
| macOS privacy prompts only on a deliberate access to a protected folder | not run (ok 2026-12-07) |

## Attention (M4)

| Check | Status |
|---|---|
| Done notification in the background | ran/ok |
| Waiting notification removed after answering; click opens the session; switched-off kind silent; sound switch | not run (ok 2026-12-07) |
| Dock badge counts waiting sessions | not run (ok 2026-12-07) |
| Waiting list: order, reason, Open, rail count, zero state | not run (ok 2026-12-07) |
| Pause during a turn, Don't pause, Resume; Pause all / Resume all | not run (ok 2026-12-07) |
| Stellwerk sends nothing the user did not type, paste or drop | not run (ok 2026-12-07) |

## History and changes (M5)

| Check | Status |
|---|---|
| Restore open sessions after a restart | superseded by "Automatic restore (M7)" |
| History: closed session listed with its last line, Resume continues the conversation | not run (ok 2026-12-07) |
| Restore offer for leftovers (a session id running outside Stellwerk at start); Select... and Discard | ok 2026-12-11 (developer, ad hoc release build 0.1.0 (3) of 57bdcda) |
| `/clear` after a prompt: the history shows the earlier conversation at once, Resume opens it in a new row | ok 2026-12-11 (developer, ad hoc release build 0.1.0 (3) of 57bdcda) |
| `/clear`: the row shows the folder name at once, the next prompt's title names it | ok 2026-12-11 (developer, ad hoc release build 0.1.0 (3) of 57bdcda) |
| An idle session reads "done", after `/exit` or Stop "ended" (own dot and colour) | ok 2026-12-11 (developer, ad hoc release build 0.1.0 (3) of 57bdcda) |
| History rows in the sidebar: ended sessions below the open ones in their group/project, click shows the detail with Resume and Start New, double click resumes; Settings > Sidebar switch off hides them, period picker disabled while off, Save applies at once | ok 2026-12-11 (developer, ad hoc release build 0.1.0 (3) of 57bdcda) |
| Changes view: header totals, Cmd+D, since session start and since last commit | not run (ok 2026-12-07) |
| Same-folder warning with two sessions; create own worktree | not run (ok 2026-12-07) |

## Release readiness (M6)

| Check | Status |
|---|---|
| German UI read with the app in German: one term per concept, nothing left in English, plurals, no truncation | ran/ok |
| VoiceOver walk over all screens | not run (moved to the roadmap backlog) |
| Full Keyboard Access walk incl. Cmd+L / Cmd+Return out of and into the terminal | not run (moved to the roadmap backlog) |

## Design view (M7)

| Check | Status |
|---|---|
| Public artifact shows signed out; private artifact after e-mail code sign-in inside the view | ok 2026-12-11 (developer, ad hoc release build 0.1.0 (3) of 57bdcda) |
| Sign-in kept after quitting and starting the app again | ok 2026-12-11 (developer, ad hoc release build 0.1.0 (3) of 57bdcda) |
| Settings > Remove design view sign-in data (also without opening a design first in this run): windows close, next open is signed out, no crash | ok 2026-12-11 (developer, ad hoc release build 0.1.0 (3) of 57bdcda) |
| Link entry: a valid link writes `.claude/design.json` and shows the design; an invalid link writes nothing; an existing file is never overwritten | ok 2026-12-11 (developer, ad hoc release build 0.1.0 (3) of 57bdcda) |
| After linking, `git status` of the project does not list `.claude/design.json` | ok 2026-12-11 (developer, ad hoc release build 0.1.0 (3) of 57bdcda) |
| Links to other sites (and Google, Apple, SSO sign-in) open in the default browser | ok 2026-12-11 (developer, ad hoc release build 0.1.0 (3) of 57bdcda) |
| Tab mode on: tab bar shows Sessions plus one tab per design; a tab dragged out stays its own window; Show Design selects it wherever it is | ok 2026-12-11 (developer, ad hoc release build 0.1.0 (3) of 57bdcda) |
| Tab mode keys: Ctrl+Tab in the Sessions tab switches sessions, in a design tab Window > Show Next/Previous Tab (expected Ctrl+Tab / Ctrl+Shift+Tab); Show All Tabs (expected Cmd+Shift+\\), Move Tab to New Window, Merge All Windows (record the shortcuts AppKit shows); Cmd+Shift+[ / ] do nothing while a design is key; Cmd+Shift+D from the Sessions tab selects the design tab | ok 2026-12-11 (developer, ad hoc release build 0.1.0 (3) of 57bdcda) |
| A session turning waiting while a design tab is in front (or a design window covers the main window) notifies | ok 2026-12-11 (developer, ad hoc release build 0.1.0 (3) of 57bdcda) |
| System setting "Prefer tabs: Always" with Stellwerk's setting off: a design still opens as its own window | ok 2026-12-11 (developer, ad hoc release build 0.1.0 (3) of 57bdcda) |
| Closing the main window with a design window open asks, then quits; design windows are not restored on the next start | ok 2026-12-11 (developer, ad hoc release build 0.1.0 (3) of 57bdcda) |
| Developer ID signed bundle under the hardened runtime: design view loads, sign-in works | ran/ok 2026-12-11 (notarized 0.1.0 (3)) |

## Terminal drop and first click (M7)

| Check | Status |
|---|---|
| A screenshot file dropped on a running session's terminal becomes an image attachment in Claude Code's prompt; several files arrive in order; a path with spaces, `'`, `(`, `&` and a non-ASCII name arrives escaped and is attached | ok 2026-12-09 (developer, verify bundle) |
| A screenshot dragged from the floating screenshot thumbnail is attached (or, without a file URL, refused) | ok 2026-12-09 (developer, verify bundle) |
| A drop on a pane that is not selected selects that session; a drop on an ended session does nothing | ok 2026-12-09 (developer, verify bundle) |
| A session dropped on a terminal types nothing; in side by side it still becomes a column | ok 2026-12-09 (developer, verify bundle) |
| Settings > Window > Accept the first click on (default): with another app active, one click on a pane header, a tab, a sidebar row and the plus button acts at once; off: the first click only activates the window | ok 2026-12-09 (developer, verify bundle) |
| With another app active, one click into a terminal of a session that is not selected selects it, with the setting on and off | ok 2026-12-09 (developer, verify bundle) |

## Tab and pane header drag (M7)

| Check | Status |
|---|---|
| A tab dragged onto another tab of the bar takes its place (from the left: after it, from the right: before it); the sidebar shows the new order | ok 2026-12-11 (developer, ad hoc release build 0.1.0 (3) of 57bdcda) |
| A tab dropped on the empty area behind the last tab becomes the last tab | ok 2026-12-11 (developer, ad hoc release build 0.1.0 (3) of 57bdcda) |
| A sidebar row of another group dropped on a tab joins that group at the tab's place; a project session dropped on an Independent tab stays where it is | ok 2026-12-11 (developer, ad hoc release build 0.1.0 (3) of 57bdcda) |
| VoiceOver on a tab offers Move tab left / right; both stop at the edges | not run |
| In side by side, a pane header dragged onto another pane moves the column there (left half: before, right half: after); dropped on a sidebar group it moves the session; a click on the header still selects the pane | ok 2026-12-11 (developer, ad hoc release build 0.1.0 (3) of 57bdcda) |

## Automatic restore (M7)

| Check | Status |
|---|---|
| First start over a version 1 `sessions.json` written by an older build: its last run is offered once for restore, the history is kept, the file is then written as version 2 | ok 2026-12-10 (developer, ad hoc release build 0.1.0 (3) of 57bdcda) |
| An older build (M5 or later) started over the version 2 file shows an empty history and leaves the file unchanged | not run (version guard in `SessionArchiveStore.load` since M5) |
| Quit with a working, an idle, a paused, an ended and a never-prompted session in two groups, side by side with an added and a closed column: the next start shows the same rows, order, groups, names, columns, page and selection without the history screen; working and idle continue (`--resume`), the never-prompted one starts fresh, paused and ended show the placeholder | ok 2026-12-11 (developer, ad hoc release build 0.1.0 (3) of 57bdcda) |
| The same after a force quit (Activity Monitor) instead of Cmd+Q | ok 2026-12-11 (developer, ad hoc release build 0.1.0 (3) of 57bdcda) |
| Resume on a restored paused row continues its conversation; Restart on a restored ended unprompted row starts a new one; Changes view still compares with the old baseline | ok 2026-12-11 (developer, ad hoc release build 0.1.0 (3) of 57bdcda) |
| A session interrupted by the usage limit, app force quit (crash) and started again: the row shows the limit with its reset; Continue now (or auto resume after the reset) continues the turn | not checkable (no usage limit hit, 2026-12-11) |
| Quit during the first second after start (before the rows appear): the next start still restores every row | ok 2026-12-11 (developer, ad hoc release build 0.1.0 (3) of 57bdcda) |
| Quit with only idle, waiting, paused or ended sessions: no dialog; with one running turn: the dialog names 1 and says the sessions come back | ok 2026-12-11 (developer, ad hoc release build 0.1.0 (3) of 57bdcda) |
| A session whose main turn ended while a background subagent still runs counts as working in the quit dialog until the subagent ends; its row stays "done" meanwhile | ok 2026-12-11 (developer, ad hoc release build 0.1.0 (3) of 57bdcda) |
| A restored session whose independent folder was deleted meanwhile is in the history, not in the sidebar | ok 2026-12-11 (developer, ad hoc release build 0.1.0 (3) of 57bdcda) |

## Waiting pulse (M8)

| Check | Status |
|---|---|
| Tabs: a waiting session in another tab of the visible tab bar pulses its tab frame 3 times at once and every 10 s; the frame is gone between bursts | ran/ok 2026-12-16 (notarized 0.2.0 (4)) |
| Side by side: a waiting session in an unselected column pulses its pane frame; the selected column keeps its accent frame and never pulses | ran/ok 2026-12-16 (notarized 0.2.0 (4)) |
| Answering the permission in the terminal (or Esc) ends the pulsing at once; selecting the session ends it too | ran/ok 2026-12-16 (notarized 0.2.0 (4)) |
| "After selecting: Seen": select the waiting session, select another one: no more pulsing until its next wait; "Pulse again": a new burst right at the deselection, also after selecting a history row in the sidebar | ran/ok 2026-12-16 (notarized 0.2.0 (4)) |
| Mode "Once": one burst only; intervals 5 s and 30 s pulse at that spacing; "Off": no frame at all; a settings save mid-wait applies at once | ran/ok 2026-12-16 (notarized 0.2.0 (4)) |
| Reduce Motion on (System Settings > Accessibility > Display): no pulsing, a steady waiting frame on the tab or pane until answered or selected, also in mode "Once" | ran/ok 2026-12-16 (notarized 0.2.0 (4)) |
| Settings sheet in German and English: the three controls, interval disabled unless "Repeat", after-selection disabled when "Off"; VoiceOver reads their labels | ran/ok 2026-12-16 (notarized 0.2.0 (4)) |

## Sidebar status sort (M8)

| Check | Status |
|---|---|
| Sidebar sorted by Status: a session going running -> waiting -> done -> ended (Stop, `/exit`) moves to the matching section each time, and its row shows the same status and token figure as its pane header | ran/ok 2026-12-16 (notarized 0.2.0 (4)); failed in 0.1.0 2026-12-12 |

## Layout fixes (0.2.1)

| Check | Status |
|---|---|
| Tabs with three or more sessions: make the window much shorter and taller, enter and leave full screen, switch to side by side and back: the tab bar keeps its one-line height and the terminal fills the rest (in 0.2.0 the bar took half the height) | ran/ok 2026-12-17 (notarized 0.2.1 (5)) |
| Changes view (Cmd+D) on a file with lines wider than the diff area: the diff starts at the top left, horizontal scrolling reaches the end of the longest line; a short diff sits at the top left, not centered (in 0.2.0 it was narrow and centered) | ran/ok 2026-12-17 (notarized 0.2.1 (5)) |
| Changes view diff: hunk headers, added, deleted and context lines keep their colours; a selection over several lines copies them with line breaks; binary file and "no changes" texts still show | ran/ok 2026-12-17 (notarized 0.2.1 (5)) |
| Changes view on a diff cut at the 3000 line limit: opens and scrolls without a noticeable stall, the truncation note shows below the diff | ran/ok 2026-12-17 (notarized 0.2.1 (5)) |
