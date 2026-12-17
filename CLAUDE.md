# Stellwerk
<!-- developer-index: v1 -->
As of: 2026-12-09

- **Product:** native macOS app to start, watch and group many Claude Code CLI sessions (open source, AGPL-3.0).
- **Users:** developers running many `claude` sessions in parallel across projects.
- **Stack:** Swift 6 / SwiftPM, macOS 15+, SwiftUI app with an embedded SwiftTerm terminal.
- **System boundary:** launches only the installed official `claude` CLI; observes it through documented hooks
  and the status line command, plus `claude agents --json` as activity probe ([docs/m0-spike.md](docs/m0-spike.md)).
  For token usage only it reads the session's Claude Code transcript files read-only (`transcript_path` from the
  status line plus `<path without .jsonl>/subagents/agent-*.jsonl`; undocumented format, m0-spike.md > Session usage).
  Also runs the user's `git` (>= 2.45): read-only towards repos (snapshot objects only in Application Support; the one
  exception is the `.claude/design.json*` line in `<commonDir>/info/exclude` when a design is linked) and
  `git worktree add` when the user creates an own worktree (the repo's hooks then run). The design view (opened by the
  user) shows the linked `https://claude.ai/artifact/<id>` in a WKWebView; the page loads what claude.ai loads (host
  classes: docs/m0-spike.md > Design view T1). No other external system.

## Units

| Unit | Purpose |
|---|---|
| `.` | SwiftPM package: `StellwerkCore` (all testable logic), `Stellwerk` (SwiftUI app, `Sources/StellwerkApp`), `stellwerk-bridge` (hook and status line helper), `StellwerkCoreTests`, `StellwerkAppTests` (app level and end to end with a stub `claude`; no Claude Code, no login shell) |

## Commands

- `node .claude/verify.js`: build, `swift test`, snapshot script test (`Tests/scripts/`), bundle into
  `.build/verify-app`, `codesign --verify`, helper smoke.
  Jobs = 80 % of the cores, or `VERIFY_JOBS` (parallel agents split the cap).
- `tools/make-app.sh`: builds `dist/Stellwerk.app` (release, ad hoc signed); `STELLWERK_CONFIG`, `STELLWERK_APP_DIR`;
  with `STELLWERK_SIGN_IDENTITY` (a keychain identity name) Developer ID signing, hardened runtime, timestamp, no
  entitlements. Every bundle gets `LICENSE.md` and a generated `THIRD_PARTY_NOTICES.md`; every pin in
  `Package.resolved` must be classified linked/unlinked in `tools/third-party/packages.txt` or the build fails.
  The bundle ID lives only in `Support/Info.plist` (privacy gate allow entry); the script forces a relink when it changes.
  App icon: source `tools/icon/icon.svg` (hand-written 1024 SVG, same style as the sibling apps); the script renders it with
  `tools/icon/render-iconset.swift` + `iconutil` into `.build/icon/AppIcon.icns` (cached until the SVG changes) and sets `CFBundleIconFile`.
  AppKit's SVG renderer ignores `stroke-opacity`: use solid colors in the icon.
- `tools/release.sh [--dry-run] [--notarize] [--test-build]`: signed ZIP in `dist/` (app, license, notices) plus a
  record of commit and tree hash; `--notarize` uploads with the keychain profile named by `STELLWERK_NOTARY_PROFILE`
  (only after the developer's explicit OK), staples and checks with `spctl`. Refuses a dirty tree and the
  `SOURCE_URL` placeholder in `tools/third-party/header.md` unless `--test-build`. Never read or print credentials.
  In Claude Code's `!` shell `codesign --timestamp` fails with "Input/output error"; run it from the agent shell or a terminal.
- CI (`.gitlab-ci.yml`, GitLab is origin): `gitleaks`, `privacy-gate` (tree mode) and `mirror:github` on `main` and
  tags, then `site-check` for `site/`. No build or test job (Linux runners, Swift needs macOS), so no `ci-verify` marker.
  The mirror is a snapshot (`tools/ci/github-snapshot.sh`): one parentless commit to GitHub `main` (forced, only while
  the pipeline commit is GitLab main's head) or the tag (never forced), without `CLAUDE.md`, `docs/plans/`,
  `docs/workpackages/`; under `.claude/` only `verify.js` may be tracked. `release.sh` records `snapshot_tree=`.

release-check: testplan=docs/release-testplan.md

## Conventions

- Code, comments, docs in English. Every new UI string in `Support/en.lproj` and `Support/de.lproj` (a test keeps the
  keys equal and used, rejects user-text literals in views and AppKit calls, integer specifiers outside a small
  allowlist, and any localization call in Core). Core returns typed values; text is made in the app. Dates, times,
  tokens and cost follow `Locale.current` through `MetricsFormat` and the presentation types (locale injectable).
  German terms: the table in `docs/README.md` > Localization. No SwiftPM resources in the app: strings come from
  `Bundle.main`.
- Group colour is `GroupColor` (palette name or `#RRGGBB` in `workspace.json`, lenient to blue, normalized to the
  palette). Computed colours come only from `Theme.groupDisplay` (lightened to 3:1) and
  `AppModel.terminalBackground` (tint by `TerminalTint`: `ContrastTests` prove `safeStrength` incl. Claude Code's
  own colours from `docs/m0-spike.md`; the slider reaches `maxStrength` and warns above `safeStrength`); the
  terminal, its padding and the selected tab share that value.
- Accessibility: icon-only controls get an `L10n` label, decorative images and status dots are hidden (the row names
  the status, texts in `AccessibilityText`), click targets are Buttons or focusable with Return/Space, every context
  menu action also has a menu bar path. An outer `.help` on a container covers every inner `.help`: put tooltips on the
  leaf views. Colours come from `Theme.Hex`; `ContrastTests` holds every pair (text 4.5:1,
  status/focus/input borders 3:1). Animations only through `Motion` (Reduce Motion; a test scans for others).
- Tests use Swift Testing (`import Testing`); fixtures are payloads recorded from a real Claude Code run, paths anonymized.

## Hard limits (open source)

- Starts only the official `claude` CLI. Never reads, stores or sends login tokens itself; never calls Anthropic
  endpoints itself. Exception: the design view, opened by the user, shows the linked `https://claude.ai/artifact/<id>`
  in an embedded WebKit view; the page loads what claude.ai loads, third-party content included (examples:
  docs/m0-spike.md > Design view T1); sign-in by e-mail code inside the view, other hosts open in the browser; WebKit
  keeps the claude.ai sign-in in Stellwerk's own data store (`~/Library/WebKit/<bundle id>/WebsiteDataStore/<uuid>`),
  removable in Settings (not removed with the app); Stellwerk's code never reads cookies or web storage and injects
  no script.
- Reads Claude Code transcripts only for token usage: regular `.jsonl` files, no links; only `type`, `message.id` and
  `message.usage` are used; nothing of them is stored or sent.
- Never writes the user's Claude Code configuration (`.claude/design.json` is Stellwerk's own file). Per-session
  hooks go in via `--settings <json>`; the status line is wrapped, the user's own one keeps running.
- No telemetry. "Not affiliated with Anthropic" notice; no "Claude" in app name or logo.
- No native replacement of Claude Code's TUI (no own input field or permission buttons): the terminal is the source of truth.
- Sends Claude Code only what the user typed, pasted or dropped, never synthetic keystrokes. A file drop pastes the
  shell-escaped paths through SwiftTerm's `pasteText` (bracketed, sanitized; paths with control characters are left
  out). Pause and resume end and start processes; the only text Stellwerk itself hands to Claude Code is the
  continue prompt as a launch argument (auto resume, Continue now).

## Docs

- [docs/README.md](docs/README.md): overview and code routing
- [docs/ROADMAP.md](docs/ROADMAP.md), [docs/project.yml](docs/project.yml): milestones M0-M7
- [docs/m0-spike.md](docs/m0-spike.md): which signals Claude Code provides and how sessions are observed
- [docs/release-testplan.md](docs/release-testplan.md): manual checks a release candidate must pass
- [docs/workpackages/](docs/workpackages/), [docs/plans/](docs/plans/): active work packages and implementation plans (plan-cli)
- [docs/design/](docs/design/): UI design (11 screens, `.dc.html` sources of the design canvas; reference only)

## Important for working in the repo

- No-go: `.build/`, `.swiftpm/` (generated).
- New hook event or status line field: extend the parser in `Sources/StellwerkCore/`, add a recorded fixture test.
- A behaviour that depends on Claude Code: verify it against a real `claude` run first and note it in `docs/m0-spike.md`.
- Token figure = all assistant usages (each `message.id` once) of the current conversation's transcript and its
  subagent files (`TranscriptScanner`, `UsageService`: status line trigger, 5 s tick, final scan after exit); it
  follows `transcript_path` (`/clear` restarts, `--resume` continues). Cost stays the status line's `total_cost_usd`,
  which also holds calls the transcripts miss (compaction, internal agents). Never use `context_window` tokens as usage.
- Status `done` = turn over with the process alive; `ended` = the process ended by exit 0, Stop or relaunch
  (elsewhere `ended` acts like `done` did after an exit). Status rules live in `SessionStatusTracker`; hooks miss interrupts and rejected permissions, so the app reconciles
  with `claude agents --json` (applied only 3 s after the last hook). Route messages by launch token, never by
  `session_id` (`/clear` changes it).
- Hooks are registered in exec form; the status line command is shell-quoted. The helper never blocks `claude`
  and never prints for hooks.
- A session's terminal view lives in one `TerminalHost` at a time and every host carries `.id("<token>-<launchGeneration>")` (a new launch gets a fresh host); the PTY starts
  only once the view has a window (safety net after 1 s with 120x32). A new session is always made visible; rows
  restored at start are not (their PTY starts through the safety net). A dormant row has no launch and no terminal
  view until Resume / Restart / Continue now; views show `DormantPlaceholder`, never the launch problem area.
- A session (session token: row, layouts, membership) has one launch at a time; each launch has its own launch token
  (bridge routing, settings file). `AppModel.deliver` routes through `launchIndex`; the probe matches by pid and is
  re-keyed to the current launch; callbacks of an older terminal view are ignored. Resume = `claude --resume <id>`
  (`currentSessionID`, follows `/clear`), never together with `--session-id`.
- Pause SIGTERMs only after an idle probe result that arrives after the last hook (a blocking `Stop` hook continues
  the turn without hooks), and calls `pauseTerminationSent()` first, otherwise the exit maps as an error.
- Notifications go through `Notifying`; the real `UNUserNotificationCenter` only in an `.app` bundle (an ad hoc
  signed bundle inside a temp folder is refused by macOS without a prompt). Tests use fakes.
  The permission belongs to the bundle id: a smoke start of any bundle can take the one system prompt; the Dock
  badge needs `.badge` in the request.
- Stop = `requestStop` + SIGTERM, so it ends as done, not error (exit 143). Session names come from Claude Code's
  terminal title (`TerminalTitle`), not from `claude agents --json` (`name` is a folder slug).
- A focused SwiftTerm view gets every non-Cmd key: shortcuts for the menu use Cmd; Ctrl+Tab is caught by a key monitor.
- Session order = `AppModel.sessions` (start order until reordered): tab bar, sidebar and current run follow it.
  Tab drops reorder it through `SessionOrder` (Core); pane headers in side by side are drag sources too.
- Drag uses the custom type `stellwerk.session-reference` (exported in `Support/Info.plist`), never plain text. The
  terminal registers only `.fileURL` (`TerminalDrop` + Core `DroppedPaths`), so session drags pass to the SwiftUI
  drop targets; a drop needs a live session (`AppModel.isLive`, read per drag callback) and selects that session.
- Setting `acceptFirstClick` (default on) applies `.allowsWindowActivationEvents` on RootView, every sheet and the
  plus popover (a new sheet or popover needs it too). The terminal keeps `acceptsFirstMouse` false: the click
  monitor already selects on the activating click, and passing it to SwiftTerm would clear a selection.
- Session records (history, open rows + view state, pending restore, restore offer) live in `sessions.json`
  (version 2, own store and rules, next to `workspace.json`; a v1 `currentRun` becomes the offer); one app instance
  holds `sessions.lock`. Every start restores the open rows by `RestorePlan` (Core) after the login environment;
  `pendingRestore` stays saved until `restoreApplied`, and nothing writes open rows while `isRestoring`. Rows keep
  their session token, each gets a fresh launch token. The open-row snapshot is observation driven and holds no
  changing time (`endedAt` = `statusSince`), so status line refreshes do not save. History resume and restore are a new row whose
  first launch carries a `ResumeRequest` through `prepareLaunch` (no second launch path); check `claude agents
  --json` first. App tests never touch the real archive or snapshot folders (`AppModel` takes them by init).
  A record's `startedAt` is the start of the current conversation (`SessionStatusTracker.conversationStartedAt`:
  the launch, or the last `/clear`); the header "since" keeps the row start. `ChangesBaseline.takenAt` dates the
  changes subtitle.
- `SessionEnd` `reason=clear` of a prompted conversation becomes a clear record in the history (own record id,
  `--resume` with the old id). The tracker keeps conversations by start stamp, so late hooks land in theirs. Ids
  handed to the history (`archivedSessionIDs`) do not count for the row's record: a row with no other prompted id
  has none. An in-terminal `/resume` back to such an id (`SessionStart` `resume`) takes its record out again.
  Every `SessionEnd` `clear` drops the Claude title after the clear record took it, so the row shows the folder name
  until the new conversation's title arrives.
- Project folders are written only by `git worktree add` and by linking a design (`DesignLinkWriter`: create-only
  `.claude/design.json` with `url` in the main checkout, plus the exclude line). Every other git call goes through `Changes/` with the
  attribute, filter, fetch and split index overrides; decide by exit status, never by git's (localized) messages.
- Sidebar history rows: `SidebarHistory` + `SidebarSections` (Core), setting `sidebarHistory`; `selectedToken` is
  computed and its one setter clears `selectedHistoryID` (a history row selection hides the session selection);
  `historyActions(of:)` runs only on demand (file system check), never per rendered row. The list is one flat
  `ForEach` over `SidebarListItem` (Core): nested `ForEach`s in the `LazyVStack` kept a row that changed section
  (Status sort) on stale content. Rows report what they show through `SessionRowLabels` (`SidebarRefreshTests`).
- Workspace state (groups, layouts, UI, settings, known projects; version 2) lives only in
  `~/Library/Application Support/Stellwerk/workspace.json`; membership, user names and tool summaries stay in
  memory. Counted strings go in `Localizable.stringsdict`.
- Every session is in one `SessionBucket` (group, Ungrouped, Independent); never treat "no group" as Ungrouped.
  `isIndependent` is fixed at launch. Folder groups cannot be dissolved; only complete scans demote them.
- Paths are stored and compared only through `ProjectPath.standardize` / `isInside`. `ProjectGroupChoice.noGroup`
  ("No group") differs from `unset`; in `recordProjectUse` a nil group keeps the stored choice.
- Shortcuts: Cmd+O new project, Cmd+N independent session, Cmd+, settings, Cmd+L focus session list, Cmd+Return
  focus the selected session's terminal; disabled while a sheet is open.
- Quit and main window close ask only while a session is working (`tracker.isWorking`: status running, a running
  subagent from `background_tasks`/`SubagentStart`, or a `busy` probe; `QuitAlert.texts(working:)` nil = no dialog).
  Hooks with `agent_id` come from a subagent and never set running (m0-spike.md > Subagents).
- Waiting pulse: `WaitingPulse` (Core, pure schedule) and `WaitingPulseCenter` (app, one loop on an injected sleep)
  pulse the tab and pane frame of a waiting session; "selected" is `selectedToken`, notified from `didSet` of
  `sessionSelection` and `selectedHistoryID`; setting `waitingPulse` in `workspace.json`; never over the selected one.
- Design view: closing the main window quits (`DesignQuit`); design windows are never restored and never keep the
  app alive. Never cache a `WKWebsiteDataStore`; removal needs released web views on the main thread, and WebKit must
  have run once in the process (else `remove(forIdentifier:)` crashes). Link folder = main checkout; a bare repo with
  worktrees links per worktree. Tab mode: an added tab is not selected by itself (`tabGroup.selectedWindow`); a
  hidden main window counts as inactive for notifications; Cmd+Shift+[ / ] stay Next/Previous Session.
- Probes of Claude Code need a temp folder outside a Claude session scratchpad (CLAUDE.md is not loaded there).
- Horizontal ScrollViews: a horizontal bar in a VStack needs `.fixedSize(horizontal: false, vertical: true)`, or it
  takes half the height; content of a two-axis ScrollView gets at least the area's size, top leading, or AppKit
  centers it (`MainAreaLayoutTests`, `ChangesLayoutTests`).
