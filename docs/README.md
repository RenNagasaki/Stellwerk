# Stellwerk documentation
As of: 2026-12-09

Documentation lives in the repo and is derived from the code. When code and docs disagree, the code wins and the docs are fixed.

## Contents

| Document | Content |
|---|---|
| [ROADMAP.md](ROADMAP.md) | Milestones M0-M7 |
| [m0-spike.md](m0-spike.md) | Signals Claude Code provides (hooks, status line, CLI flags) and the resulting design |
| [release-testplan.md](release-testplan.md) | Manual checks a release candidate must pass, with the last run |
| [design/](design/) | UI design, 11 screens (sources of the design canvas, see below) |

## Design screens

Layout of all screens on the canvas: [design/canvas.json](design/canvas.json). The `.dc.html` files are the design
sources; they do not render standalone and serve as reference for layout, wording and states.

| Screen | File |
|---|---|
| Work view with terminal | [design/Main.dc.html](design/Main.dc.html) |
| Overview of all sessions | [design/Uebersicht.dc.html](design/Uebersicht.dc.html) |
| Side by side (ultrawide, sidebars collapsed) | [design/Split.dc.html](design/Split.dc.html) |
| New project dialog | [design/NeueSession.dc.html](design/NeueSession.dc.html) |
| Settings | [design/Einstellungen.dc.html](design/Einstellungen.dc.html) |
| Plus menu | [design/PlusMenu.dc.html](design/PlusMenu.dc.html) |
| Context menus (session, group) | [design/Kontextmenue.dc.html](design/Kontextmenue.dc.html) |
| Notifications and limit | [design/Benachrichtigungen.dc.html](design/Benachrichtigungen.dc.html) |
| Changes of a session | [design/Aenderungen.dc.html](design/Aenderungen.dc.html) |
| History | [design/Verlauf.dc.html](design/Verlauf.dc.html) |
| First start (empty state) | [design/Leer.dc.html](design/Leer.dc.html) |

Agreed deviations: the terminal area shows Claude Code's own TUI; the native input field, permission buttons and
mode/model switcher drawn inside it are not built. A per-model weekly limit is not shown (Claude Code does not provide it). The settings header says "Applies to new
sessions. Open sessions keep running where they are." instead of the design's "existing sessions and groups stay
unchanged", because Save can rescan folder groups and switches the usage display at once. Notifications and the "Waiting for
you" list offer only "Open" (no allow, deny or answer buttons): Claude Code's terminal stays the only place to answer.
The changes view is read-only: it offers "Open in editor" but not the design's "Let Claude commit" (it would type into
the terminal) or "Reset file" (it would write into the project). It shows all changes of the session's working tree,
not only the session's own edits, and says so. The design view (M7) has no screen in `docs/design/`: it shows the
linked artifact itself, with a plain link entry and error texts.

## System overview

```mermaid
flowchart LR
    App[Stellwerk app] -->|PTY: claude --session-id --settings| CLI[claude CLI]
    CLI -->|hook JSON| Bridge[stellwerk-bridge hook]
    CLI -->|status line JSON| Wrapper[stellwerk-bridge statusline]
    Bridge -->|Unix socket| App
    Wrapper -->|Unix socket| App
    Wrapper -->|exec| UserStatus[user's own status line]
    App -->|claude agents --json| CLI
    App -->|git: snapshot, diff, worktree add| Repo[user's git repos]
    App -->|design view, user-opened: WKWebView| Web[claude.ai artifact]
    App -->|create .claude/design.json, exclude line| Repo
```

## Units

**StellwerkCore** (`Sources/StellwerkCore/`): all logic without UI, tested in `Tests/StellwerkCoreTests/`.
Parsers (`HookEvent`, `StatusLineSnapshot`), the shared input types (`Inputs.swift`), the subscribed hook events,
the status model (`Status/`), the bridge between helper and app (`Bridge/`), launching and probing `claude`
(`Launch/`), the attention rules (`Attention/`: waiting list order, limit reset and auto resume planner,
notification policy, the waiting pulse schedule `WaitingPulse` and its setting), the workspace: groups (manual or from folders), buckets (group, Ungrouped, Independent), sidebar
sections, layouts, selection rules, settings, known projects and the store (`Workspace/`), and the read-only file
system side of projects: folder scan, folder listing with git branch, independent session folders (`Projects/`),
the session archive and history rules (`History/`: session records, `sessions.json` store with its lock, day
sections and filters) and git access (`Changes/`: git resolution, locating, snapshots in a private object folder,
diffs and their parsers, own worktree planning and creation) and the design view logic (`Design/`: link folder from
the located repo, reading and create-only writing of `.claude/design.json` with the `info/exclude` line, the web view
navigation policy, the "Open designs as tabs" setting).

**Stellwerk** (`Sources/StellwerkApp/`): the SwiftUI/AppKit app. One main window (plus design windows) with a left sidebar (or rail), a main
area in three arrangements (Tabs, Side by side, Overview) and a right group panel (or rail). `AppModel` owns the
socket server, the login environment, the sessions in start order, selection, group membership and user names
(in memory), the open sheet (settings, new project, independent session) and the folder scans; `WorkspaceModel`
persists groups, layouts, UI state, settings and known projects; `ActivityProbeService` runs the one shared
activity probe; `SessionController` owns one session and its current launch (launch token, terminal view, tracker); pause, resume,
restart and relaunch end and start processes. `AttentionCenter` turns status changes into notifications, the Dock
badge and auto resume after a limit; `WaitingPulseCenter` pulses the tab and pane frame of a waiting, unselected
session (one loop on an injected sleep, static frame under Reduce Motion); `Notifications.swift` holds the notifier (`UNUserNotificationCenter` only in an
`.app` bundle), Dock badge and app activity behind protocols. `SessionArchiveModel` keeps `sessions.json` up to date;
the history screen (`HistoryScreen`) shows the history and the restore offer. `ChangesService` takes and compares
snapshots for the changes sheet and the header totals; the worktree sheet moves a session into its own worktree. `DesignWindows` keeps one design window per link folder
(own window or a tab in the main window's tab group, never restored, never keeps the app alive; `DesignQuit` makes a
closed main window quit); its page shows the linked artifact in a WKWebView on Stellwerk's own data store
(`DesignWebView.swift`) or the link entry, and Settings removes that store (`DesignWebDataRemover`).

**stellwerk-bridge** (`Sources/StellwerkBridge/`): the helper in `Contents/Helpers/`. `hook` forwards a reduced hook
payload to the app and always exits 0 silently; `statusline` forwards the status line JSON, then execs the user's own
status line.

**Bundle** (`tools/make-app.sh`, `Support/`): `Stellwerk.app` with the helper, `Info.plist` (also embedded in the
binary), the `en`/`de` string files and `InfoPlist.strings`, `LICENSE.md` and `THIRD_PARTY_NOTICES.md` (built from
`tools/third-party/`). Ad hoc signed by default; with `STELLWERK_SIGN_IDENTITY` signed with a Developer ID and the
hardened runtime. **Release** (`tools/release.sh`): signed ZIP in `dist/`, optionally notarized, stapled and checked
with `spctl`, plus a record of commit, tree hash and the GitHub snapshot tree (`snapshot_tree`). **Mirror**
(`.gitlab-ci.yml`, `tools/ci/github-snapshot.sh`): GitLab CI pushes a snapshot of `main` and tags to the public GitHub
repository; website content lives in `site/`.

## Data flows

1. At start the app reads the user's login environment once, starts the socket server and loads
   `~/Library/Application Support/Stellwerk/workspace.json` (version 2: groups with their origin, layouts, UI
   state, settings, known projects, last folder; a version 1 file is read with default settings). Changes are
   saved 0.5 s after the last one and on quit; an unreadable file is renamed to `workspace.json.broken-<time>`,
   and a file from a newer version or one that cannot be read or moved aside is left untouched. With "Detect
   folders as groups" it scans the main folder off the main actor (`FolderScanner`) and reconciles the folder
   groups (`FolderGroups`); the same runs on every Save of the settings in that mode.
   Sessions start from the plus menu (known project: resolved group, `ProjectGroups`), the new project dialog
   (folder browser through `FolderLister`; records the project and its group choice) or as an independent session
   (Cmd+N: `IndependentFolder` creates `<root>/<yyyy-MM-dd>-<slug>`, default root `~/claude-sessions`).
2. It writes a per-session settings file (hooks in exec form, wrapped status line) to its temp folder and starts
   `claude --session-id <token> --settings <file>` in the terminal. The user's own configuration is only read.
   Without a working bridge it starts `claude` without `--settings` and shows "no signals".
3. Each hook call sends an envelope with the launch token, a monotonic stamp and a short `tool_summary` (the
   tool input itself is dropped); `AppModel` routes it by token to the session, whose `SessionRouter` feeds the
   `SessionStatusTracker`. It drops stale messages and derives the status, the last activity and `statusSince`.
   The envelope also keeps `agent_id`/`agent_type` and the `background_tasks` of `Stop`/`SubagentStop` (id, type,
   status): hooks from inside a subagent never turn a done session into running, and the running subagents (last
   task list plus `SubagentStart`) make the session **working** (`isWorking`: status running, a running subagent,
   or a `busy` probe result).
4. Each status line refresh sends its JSON; `StatusLineSnapshot` yields cost, context fill, limits and the
   `transcript_path`, shown through `MetricsFormat` (app, by locale). The wrapper then runs the user's effective
   status line. The refresh, a 5 s tick for live sessions and one final scan after an exit make `UsageService`
   read the appended part of the conversation's transcript and its `subagents/agent-*.jsonl` files
   (`TranscriptScanner`, off the main actor, at most two at once): the token figure counts every answer once,
   subagents included; the header tooltip splits it (`UsagePresentation`).
5. One shared `claude agents --json` call per tick serves all sessions (catches Esc and rejected permissions,
   which fire no hook): interval 2 s / 5 s / none by `ActivitySchedule`, results matched by pid through
   `ActivityDispatch`. The PTY exit ends the session; Stop requests the stop first, so it ends as done.
6. Claude Code's terminal title (`✳`/`◐` glyph + task title) reaches `setTerminalTitle`; `TerminalTitle.parse` turns it
   into the session name unless the user renamed the session.
7. Each launch has its own launch token; `AppModel.deliver` routes bridge messages through `launchIndex` to the
   session, and messages of an earlier launch are dropped. Pause waits for the end of the turn (an idle probe result
   after the last hook), then SIGTERMs; Resume starts `claude --resume <Claude session id> --settings <file>` in the
   same row, Restart a new `--session-id` when there is nothing to resume. A turn the usage limit interrupted is
   relaunched 60 s after the window resets with the continue prompt as argument (setting "Resume automatically").
8. `AttentionCenter` applies `NotificationPolicy` to every status change: notifications only while the app is not
   active and per the settings switches, one shared limit notification; the Dock badge and the waiting list count
   the waiting sessions. A click on a notification reveals the session.
9. `SessionArchiveModel` keeps `~/Library/Application Support/Stellwerk/sessions.json` (version 2, its own file; one
   app instance holds `sessions.lock`, a second starts with an empty archive and restores nothing): the history
   (closed sessions, at most 500), the **open rows** (`OpenSession` per row in session order: record, launch state,
   prompted, pending pause, limit interruption, auto resume opt-out, Claude title, clear-record ids, row start) with
   the **view state** (`RunView`: selection, side-by-side columns, temporary and "all open" layout, page, sticky pane),
   both written by one observation-driven snapshot (saved 0.5 s after the last change and at the latest 2 s after the
   first, and on quit), and the restore offer (at most 50). At start `beginRun` moves the open rows into
   `pendingRestore`, which stays saved until the rows exist again (a quit or crash meanwhile keeps them; the start
   prune keeps their baselines). Once the login environment is loaded, `RestorePlan` decides per row: a row whose
   process ran launches at once (`--resume <id>` with its baseline, or plainly when unprompted); a pending pause, a
   limit-interrupted turn and an ended process come back as **dormant rows** (no process, a placeholder with Resume,
   Restart or Continue now; auto resume works on a dormant limit row); a launching row whose id runs outside
   Stellwerk goes to the offer (a pid of the previous run is checked again after 2 s); a missing folder sends a
   prompted row to the history. Every row keeps its session token and gets a fresh launch token; restored rows are
   not revealed one by one. While restoring, start, history and offer actions wait. The history screen with
   "Restore all / Select... / Discard" shows only when nothing was restored and an offer exists (leftovers, or a
   version 1 file whose `currentRun` becomes the offer). Closing a row records it in the history.
   A `/clear` after a prompt adds the ended conversation to the history at once (resume with its old id); a row whose
   prompted conversations are all there has no record of its own until the next prompt, and an in-terminal
   `/resume` back to one takes that entry out again. A record's start is the start of its conversation.
   History Resume and Restore start a new row whose first launch is `claude --resume <id> --settings <file>` through
   the same `prepareLaunch` as every launch; an id that `claude agents --json` shows running outside Stellwerk is not
   started. With "Show history in the sidebar" (settings, default on, period Today / 7 days / 30 days / All, default
   7 days) `SidebarHistory` picks the records ended in the period (re-evaluated every minute, conversations open in a
   row left out) and `SidebarSections` puts them as "ended" rows below the open rows of their group, Ungrouped,
   Independent, project or the ended status section. A selected history row (`selectedHistoryID`, exclusive with the
   session selection) shows `HistoryDetail` with Resume / Start New / Remove from History.
10. For a session in a git folder `ChangesService` locates the repo and takes a baseline before the PTY starts (at
    most 2 s): `git add -A` and `write-tree` on a copy of the repo's index with the objects in
    `Application Support/Stellwerk/snapshots/<id>` (repo objects as alternate; the repo's attributes, filters, lazy
    fetch and split index switched off), so nothing in the project changes. The header totals and the changes sheet
    compare a fresh snapshot with the baseline or with `HEAD` (`git diff --raw --numstat -z`, one file at a time for
    the unified diff), debounced after write tools and `Stop`, only for sessions on screen.
11. Two live sessions in the same working root that both called a write tool show a warning bar
    (`WriteConflicts`). "Create own worktree" runs `git worktree add -b stellwerk/<name>
    <parent>/<repo>.worktrees/<name> HEAD` (the repo's own hooks run as with a manual call), then relaunches the
    session with `--resume` in the new folder and takes a new baseline. Folder scans skip `*.worktrees` folders.
12. Show Design (header button, compact pane button, Cmd+Shift+D) takes the session's located repo through
    `DesignLink.location` (main checkout; no new git call) and opens that folder's design window. The page reads
    `.claude/design.json`: a valid `url` loads in the web view (first show and Reload only; main frame stays on
    `https://claude.ai`, other https links open in the browser, `DesignNavigationPolicy`); without a file the link
    entry runs `DesignLinkWriter`, the only write into a project besides `git worktree add`: it appends
    `.claude/design.json*` to `<commonDir>/info/exclude` once, then creates the file with `O_EXCL` and only `url`.

## Where is what in the code

| Concern | Location |
|---|---|
| Hook payload parsing | `Sources/StellwerkCore/HookEvent.swift` |
| Status line parsing (cost, context, limits, transcript path) | `Sources/StellwerkCore/StatusLineSnapshot.swift` |
| Token usage from transcripts (reader, scanner, totals) | `Sources/StellwerkCore/Usage/` |
| Usage service, header tooltip text | `Sources/StellwerkApp/Usage/` |
| Subscribed hook events | `Sources/StellwerkCore/SubscribedHookEvents.swift` |
| Status rules, routing, exit mapping | `Sources/StellwerkCore/Status/` |
| Tokens, cost, percent and reset time by locale | `Sources/StellwerkApp/MetricsFormat.swift` |
| Wire format, socket server and client, envelope | `Sources/StellwerkCore/Bridge/` |
| Settings file and effective user settings | `Sources/StellwerkCore/Bridge/SessionSettings.swift`, `Sources/StellwerkCore/Bridge/EffectiveSettings.swift` |
| Login environment, launch command, activity probe, schedule and dispatch, terminal title | `Sources/StellwerkCore/Launch/` |
| Tool summary in the hook envelope | `Sources/StellwerkCore/Bridge/ToolSummary.swift` |
| Last activity of a session | `Sources/StellwerkCore/Status/SessionActivity.swift` |
| Waiting list order, limit reset and auto resume planner, notification policy, status change type | `Sources/StellwerkCore/Attention/` |
| Notifications, Dock badge, auto resume, notifier and badge protocols | `Sources/StellwerkApp/AttentionCenter.swift`, `Sources/StellwerkApp/Notifications.swift` |
| Waiting pulse of tab and pane frame (schedule, setting, driver, frame modifier) | `Sources/StellwerkCore/Attention/WaitingPulse.swift`, `Sources/StellwerkApp/WaitingPulseCenter.swift` |
| Groups, sidebar sections, layouts, selection, workspace store, account limits | `Sources/StellwerkCore/Workspace/` |
| Settings, known projects, folder group reconcile, project group rule, buckets, usage display | `Sources/StellwerkCore/Workspace/AppSettings.swift`, `Sources/StellwerkCore/Workspace/KnownProject.swift`, `Sources/StellwerkCore/Workspace/FolderGroups.swift`, `Sources/StellwerkCore/Workspace/ProjectGroups.swift`, `Sources/StellwerkCore/Workspace/SessionBucket.swift`, `Sources/StellwerkCore/Workspace/UsageDisplay.swift` |
| Folder scan, folder listing, independent folders, path standardizing | `Sources/StellwerkCore/Projects/` |
| Helper CLI | `Sources/StellwerkBridge/main.swift` |
| App entry, window, menu commands, quit confirmation (working sessions only) | `Sources/StellwerkApp/StellwerkApp.swift`, `Sources/StellwerkApp/AppDelegate.swift`, `Sources/StellwerkApp/RootView.swift` |
| Status labels, colours, shared components, string lookup | `Sources/StellwerkApp/StatusPresentation.swift`, `Sources/StellwerkApp/Components.swift`, `Sources/StellwerkApp/Theme.swift`, `Sources/StellwerkApp/L10n.swift` |
| App model, workspace model, shared probe | `Sources/StellwerkApp/AppModel.swift`, `Sources/StellwerkApp/WorkspaceModel.swift`, `Sources/StellwerkApp/ActivityProbeService.swift` |
| Sidebar and rails | `Sources/StellwerkApp/Sidebar.swift`, `Sources/StellwerkApp/SidebarItems.swift`, `Sources/StellwerkApp/Rails.swift`, `Sources/StellwerkApp/LimitViews.swift` |
| Tabs, side by side, overview, group panel | `Sources/StellwerkApp/TabsView.swift`, `Sources/StellwerkApp/SideBySideView.swift`, `Sources/StellwerkApp/SplitPanes.swift`, `Sources/StellwerkApp/SplitModel.swift`, `Sources/StellwerkApp/OverviewView.swift`, `Sources/StellwerkApp/GroupPanel.swift`, `Sources/StellwerkApp/MainArea.swift` |
| Context menus, dialogs, drag | `Sources/StellwerkApp/ContextMenus.swift`, `Sources/StellwerkApp/Dialogs.swift`, `Sources/StellwerkApp/SessionDrag.swift` |
| Plus menu, new project dialog, settings, start screen, folder services | `Sources/StellwerkApp/PlusMenu.swift`, `Sources/StellwerkApp/NewProjectModel.swift`, `Sources/StellwerkApp/NewProjectSheet.swift`, `Sources/StellwerkApp/SettingsSheet.swift`, `Sources/StellwerkApp/StartScreen.swift`, `Sources/StellwerkApp/FolderServices.swift` |
| Session, launches (pause, resume, restart), terminal hosting | `Sources/StellwerkApp/SessionController.swift`, `Sources/StellwerkApp/TerminalViews.swift` |
| File drop on a terminal | `Sources/StellwerkCore/Terminal/DroppedPaths.swift`, `Sources/StellwerkApp/TerminalDrop.swift`, `Sources/StellwerkApp/TerminalViews.swift` |
| Session records, archive and store, history sections and filters | `Sources/StellwerkCore/History/`, `Sources/StellwerkCore/Persistence/StoredFile.swift` (broken-file rename shared with the workspace store) |
| Git resolution, locating, snapshots, diffs and parsers, worktree planning | `Sources/StellwerkCore/Changes/`, `Sources/StellwerkCore/Launch/CommandRunner.swift` (`ErrorReportingCommandRunning`) |
| Write tools, same-folder conflicts | `Sources/StellwerkCore/Status/WriteTools.swift`, `Sources/StellwerkCore/Workspace/WriteConflicts.swift` |
| Archive model, history screen, restore, dormant rows | `Sources/StellwerkApp/SessionArchiveModel.swift`, `Sources/StellwerkApp/HistoryScreen.swift`, `Sources/StellwerkApp/HistoryPresentation.swift`, `Sources/StellwerkApp/DormantPlaceholder.swift`, `Sources/StellwerkCore/History/RestorePlan.swift`, `Sources/StellwerkCore/History/OpenSession.swift` |
| History rows in the sidebar, detail card | `Sources/StellwerkCore/History/SidebarHistory.swift`, `Sources/StellwerkCore/Workspace/SidebarSections.swift`, `Sources/StellwerkCore/Workspace/SidebarListItem.swift`, `Sources/StellwerkApp/SidebarItems.swift`, `Sources/StellwerkApp/HistoryDetail.swift` |
| Changes service and sheet, worktree sheet | `Sources/StellwerkApp/ChangesService.swift`, `Sources/StellwerkApp/ChangesViews.swift`, `Sources/StellwerkApp/WorktreeSheet.swift` |
| UI strings and plurals | `Support/en.lproj/`, `Support/de.lproj/` (strings and stringsdict) |
| Bundle script, release script, third-party notices, Info.plist | `tools/make-app.sh`, `tools/release.sh`, `tools/third-party/`, `Support/Info.plist`, `Support/*.lproj/InfoPlist.strings` |
| CI, GitHub snapshot mirror and its test | `.gitlab-ci.yml`, `.gitleaks.toml`, `tools/ci/github-snapshot.sh`, `Tests/scripts/github-snapshot-test.sh` |
| Website content (rule: site folder of the website project) | `site/` |
| Design link folder, link file reader and writer, navigation policy, tab setting | `Sources/StellwerkCore/Design/` |
| Design windows and tabs, web view and data store removal, page, entry points, quit rule | `Sources/StellwerkApp/DesignWindows.swift`, `Sources/StellwerkApp/DesignWebView.swift`, `Sources/StellwerkApp/DesignPage.swift`, `Sources/StellwerkApp/DesignModel.swift`, `Sources/StellwerkApp/DesignViews.swift`, `Sources/StellwerkApp/DesignQuit.swift` |
| Contrast math, terminal tint | `Sources/StellwerkCore/Color/` |
| Custom group colour panel | `Sources/StellwerkApp/GroupColorPanel.swift` |
| Reduce motion, accessibility texts | `Sources/StellwerkApp/Motion.swift`, `Sources/StellwerkApp/AccessibilityText.swift` |
| Tests | `Tests/StellwerkCoreTests/` (core), `Tests/StellwerkAppTests/` (app model and end to end with a stub `claude`) |
| Check command | `.claude/verify.js` |

## Localization

- App languages: English (development language) and German. UI text comes only from `L10n` in
  `Sources/StellwerkApp/L10n.swift` with literal keys; `StellwerkCore` returns typed values and never user text.
- Count-dependent text is a plural in `Localizable.stringsdict` (`L10n.plural`, forms `one` and `other`, count as
  `%ld`; further arguments start at `%2$@`, as in `header.tokens`). An integer
  specifier in `Localizable.strings` is allowed only for the non-count keys listed in `LocalizationTests`.
- Strings follow the app language; dates, times and numbers follow `Locale.current` through
  `Sources/StellwerkApp/MetricsFormat.swift` (tokens, cost in USD, percent, reset time) and
  `HistoryPresentation` (day headers, times). Both take the locale and time zone as parameters.
- `InfoPlist.strings` localizes the exported type description; the English description is the key.
- Kept as is: symbols and numbers (`+12`, the minus sign, the middle dot separator), user, project and session
  names, paths, git and Claude Code output.
- German style: informal "du", typographic quotes („Name“), an ellipsis with a space before it ("Umbenennen …"),
  status words in lower case ("läuft", "wartet", "fertig", "pausiert").

| Concept | English | German |
|---|---|---|
| session | session | Sitzung |
| group | group | Gruppe |
| project | project | Projekt |
| history | history | Verlauf |
| changes | changes | Änderungen |
| worktree | worktree | Worktree (der) |
| limit | limit, usage limit | Limit, Nutzungslimit |
| 5-hour limit window | 5 hours | 5 Std. |
| pause | pause, paused | pausieren, pausiert |
| resume | resume | fortsetzen |
| waiting | waiting | wartet |
| done (turn over, process runs) | done | fertig |
| ended (process ended) | ended | beendet |
| error | error | Fehler |
| independent session | independent session | unabhängige Sitzung |
| ungrouped, no group | Ungrouped, No group | Ohne Gruppe |
| turn | turn | Antwort |
| notification | notification | Mitteilung (as in the macOS settings) |
| colour, custom colour | colour, Custom Colour… | Farbe, Eigene Farbe … |
| terminal tint | terminal tint | Terminal-Tönung |
| appearance (settings section) | Appearance | Darstellung |
| window (settings section), accept the first click | Window, Accept the first click | Fenster, Ersten Klick annehmen |
| design (button, menu) | Design, Show Design | Design, Design zeigen |
| design view (feature, settings section) | design view | Designansicht |
| design window | design window | Designfenster |
| design view sign-in data | design view sign-in data | Anmeldedaten der Designansicht |
| subagent | subagent | Sub-Agent |
| main conversation | main conversation | Hauptunterhaltung |
| cache write, cache read | cache write, cache read | Cache schreiben, Cache lesen |
| context fill | context fill | Kontextfüllung |
