# Roadmap - Stellwerk

## M0: Foundation and feasibility spike
- [x] Repo basics: license, verify, roadmap, project profile, CLAUDE.md, design reference in `docs/design/`
- [x] SwiftPM package `StellwerkCore` with test target
- [x] Spike: `--settings` hooks merge with user hooks, `PermissionRequest` timing, status line payload, `--resume` across directories, `claude agents --json` (`docs/m0-spike.md`)
- [x] Parsers for hook payloads and status line JSON with tests

## M1: One session
- [x] App target (SwiftUI) and `.app` bundle script
- [x] Embedded terminal (SwiftTerm) running `claude` in a PTY
- [x] Hook bridge helper and local socket, generated `--settings` per session
- [x] Status line wrapper that chains the user's own status line
- [x] Status model (running, waiting, done, paused, error, limit) from hook events and process exit
- [x] Header with tokens, cost and 5-hour/weekly limits

## M2: Many sessions
- [x] Left sidebar sorted by group, project or status; search
- [x] Tabs and side-by-side columns (8 and more), saved layouts
- [x] Both sidebars collapsible
- [x] Overview of all sessions
- [x] Context menus for session and group, drag between groups

## M3: Projects and settings
- [x] Plus menu: new project, independent session, known projects
- [x] New project dialog (folder and group)
- [x] Independent sessions in their own folder under `~/claude-sessions`
- [x] Settings: main folder, groups manual or from non-repo folders, notifications, token and dollar display
- [x] First start (empty state)

## M4: Attention
- [x] "Waiting for you" column
- [x] Notifications and Dock badge
- [x] Limit display and resume after the limit window resets
- [x] Pause (stop after the current turn) and resume via `--resume`

## M5: History and changes
- [x] History of ended sessions with resume
- [x] Restore open sessions after an app restart
- [x] Changes view (diff since session start and since last commit)
- [x] Warning when two sessions write in the same working directory, create own worktree

## M6: Release readiness
- [x] German and English localization
- [x] Accessibility pass
- [x] README with "not affiliated with Anthropic" notice, privacy statement (no telemetry, no tokens)
- [x] Re-check that the notification permission survives an update of the signed build

## M7: First public release (0.1.0)
- [x] Keep conversations ended by `/clear` in the history (resume via `claude --resume <old id>`)
- [x] Sidebar: double click on a session that is not visible opens the view that holds it; sidebar name follows the terminal title
- [x] Design view: show the Claude Design artifact linked in `.claude/design.json` in an embedded web view; link it from the UI (writes `design.json` with the URL); hard limits and privacy statement amended for it
- [x] Terminal background tinted by its group colour (strength slider in settings); group colour freely choosable
- [x] Public GitHub mirror (privacy gate, `site/`, mirror CI job) that gives the AGPL source URL for README and release
- [x] Sidebar: "Ended" apart from "Done", history as ended rows in groups and projects (setting, default on), row name follows the new conversation after `/clear`
- [x] Terminal accepts dropped files as shell-escaped paths (like Terminal.app); setting "Accept first click" (default on) so one click on an inactive Stellwerk window activates and acts
- [x] Restore the last workspace on every start without asking (open sessions in order, paused and ended rows, side-by-side columns, selection); quit asks only while sessions work
- [x] Signed and notarized build

## M8: Next release (0.2.0)
- [x] Waiting attention: setting to pulse the tab and side-by-side pane frame of a waiting session (off / once / every 5, 10 or 30 s, 3 pulses per burst, until answered or selected; after a selection acknowledged or pulsing again); Reduce Motion shows a static highlighted frame instead; colours through Theme and ContrastTests

## Backlog
- [ ] Keep a prompted conversation left by an in-terminal `/resume` (`SessionEnd` `reason=resume`) in the history, like `/clear`
- [ ] Re-check usage limit signal (`StopFailure` `rate_limit`) when a limit is hit (moved from M6, 2026-12-08)
- [ ] GUI automation of the remaining manual checks (drag on a terminal, keys with a focused terminal, dividers) via the Accessibility API or XCUITest
- [ ] Manual accessibility walk of the release build: VoiceOver over all screens (no unlabeled element, status and terminal announcements) and Full Keyboard Access (every action, Cmd+L / Cmd+Return out of and into the terminal)
- [ ] Full Disk Access hint: macOS asks again for every protected location a session first touches (Documents, Desktop, Downloads, iCloud, volumes, other apps' data), because `claude` runs as Stellwerk's child; detect missing Full Disk Access in Core (probe injectable, yes/no only), show a dismissable hint with a button to the System Settings pane, re-check on app activation; README setup section and release testplan item (after design-view; settings UI is shared with running plans)
- [ ] Design tabs: larger tab title font than the native window tab bar allows (would need an own tab bar instead of NSWindow tabbing, incl. drag out, merge and Show All Tabs)
- [x] Sidebar row keeps a stale status and token figure while the session's pane shows the current one (observed 2026-12-12 in 0.1.0: an ended session shows "Done" and an old token count in the sidebar; Stop itself ends as Ended); trigger: Status sort, a row that changes section
- [ ] Sidebar row: show the session's cost (total_cost_usd, respecting the usage display setting) next to the token figure
- [ ] Close and quit dialog says a session is still running although it is done (observed 2026-12-17 while shooting the site screenshots)
- [ ] History entry of a project showed only a check mark without the summary line (observed 2026-12-17 while shooting the site screenshots)
