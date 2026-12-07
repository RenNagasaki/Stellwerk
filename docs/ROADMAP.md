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
- [ ] German and English localization
- [ ] Accessibility pass
- [ ] README with "not affiliated with Anthropic" notice, privacy statement (no telemetry, no tokens)
- [ ] Signed and notarized build
- [ ] Re-check usage limit signal (`StopFailure` `rate_limit`) when a limit is hit
- [ ] Re-check that the notification permission survives an update of the signed build

## Backlog
- [ ] GUI automation of the remaining manual checks (drag on a terminal, keys with a focused terminal, dividers) via the Accessibility API or XCUITest
- [ ] Public GitHub mirror (privacy gate, `site/`, mirror CI job) that gives the AGPL source URL for README and release
