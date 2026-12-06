# M2: many sessions (sidebar, tabs, side by side, overview, groups)

Implementation plan: [2026-12-06-m2-many-sessions](../plans/2026-12-06-m2-many-sessions.md)

## Goal

Stellwerk runs and shows many Claude Code sessions in one window: a sidebar that sorts them by group, project or
status with search, tabs and side-by-side columns (8 and more) with saved layouts, collapsible sidebars on both
sides, an overview of all sessions, context menus for session and group, and drag between groups. This is
milestone M2 of docs/ROADMAP.md; all five M2 roadmap tasks are ticked by this plan.

## Starting point

- M1 (626894d): one window with one session. `AppModel` owns the `BridgeServer`, the login environment and one
  `SessionController`; `SessionController` owns the settings file, the SwiftTerm view, the tracker (inside a
  one-token `SessionRouter`) and its own activity probe. `SessionRouter` already routes by launch token for any
  number of sessions.
- The activity probe runs `claude agents --json` per session; the output lists every running session.
- The helper forwards a reduced hook envelope: scalar fields only, `tool_input` and `prompt` are dropped.
- Header shows folder, status, tokens, cost and the 5-hour/weekly limits of the session's last status line.
- Verified 2026-12-06 (Claude Code 2.1.337, in the developer's terminal): Claude Code sets the terminal title to
  `<glyph> <task title>` (`✳` idle, `◐`-style spinner while busy). `claude agents --json` `name` is only a
  folder slug (`stellwerk-4c`), not the task title.
- Decisions of this session (developer): session name = Claude Code's own terminal title, the user can rename;
  overview card line = short tool summary from `tool_input`; saved layout = rule + grid; right sidebar = group
  panel (the waiting column comes in M4); groups live in Stellwerk's own store.

## Scope

1. **Many sessions:** the app keeps an ordered list of sessions. "New session" (File > New Session, Cmd+N, the
   sidebar button) still opens the folder panel (the plus menu is M3) and starts a further session; any number
   may run at once. Each session keeps its own terminal view, settings file and tracker; `AppModel` routes every
   bridge message by launch token to its session (unknown tokens dropped). A new session always becomes visible
   at once (see the plan's shared design), so its terminal gets a window and its PTY starts. At launch the folder
   panel no longer opens by itself: with no session the main area shows the M1 empty view (title, message,
   Choose folder), the right panel only its collapse button, the overview one hint line; a search without hits
   shows "No sessions match". "Live" below means the process runs (as opposed to the status "running").
2. **One shared activity probe:** one `claude agents --json` call per tick serves all sessions (matched by the
   terminal's child pid); interval = the shortest need of all sessions (2 s while any is running or waiting,
   5 s while any is done, no call when none needs it); one call at a time, 5 s timeout, failures ignored.
   The tracker's 3 s quiet period after the last hook stays.
3. **Session name:** user name if renamed, else the title Claude Code sets on the terminal (OSC title with the
   leading status glyph stripped; generic titles such as "Claude Code" ignored, exact strings per T0; a title is
   stored only when it changed), else the folder name. With `CLAUDE_CODE_DISABLE_TERMINAL_TITLE` set, Claude Code
   sends no title and the folder name stays (expected). Project = the launch folder (label = last path
   component; different paths with equal labels get parent components added until unique; the same path twice
   keeps one label).
4. **Groups:** user groups with name, colour (fixed palette of 6) and order, plus the fixed "Ungrouped" section
   (always last; its header menu offers only All side by side and Stop all). A new group gets the next unused
   palette colour (wrapping). A new session joins the group of the selected session, else
   Ungrouped. Groups and their order, colours and names persist; which session is in which group lives in memory
   (sessions do not survive a restart before M5).
5. **Left sidebar:** header with the number of open sessions; account-wide limits on top (5-hour and weekly, from the newest status line of any session),
   "New session" button, search field (Cmd+K focuses it), sort control Groups / Projects / Status, sections with counts by status,
   rows with status dot, name, project, tokens, status label; "New group" at the bottom. Search matches name,
   project and group (case and diacritic insensitive). Collapsible (Cmd+B) to a 56 pt rail with one status
   button per session and a compact limit indicator (two small bars, tooltip with percent and reset). Status order: waiting, error, limit, running, done, paused.
6. **Main area, three arrangements** (segmented control + Cmd+1 Tabs, Cmd+2 Side by side, Cmd+0 Overview):
   - Tabs: the session header (group / project, running since, tokens, cost, Stop) and a tab bar with the sessions
     of the selected session's group; Ctrl+Tab / Ctrl+Shift+Tab and Cmd+Shift+] / Cmd+Shift+[ switch sessions in
     the order of the visible (search-filtered) sidebar, wrapping around. If T0 shows that a focused terminal
     swallows Ctrl+Tab, only the Cmd+Shift pair is bound.
   - Side by side: header "N sessions side by side" with the groups shown; a grid of panes per page (columns
     1-12, rows 1-3, at most 12 panes per page; min pane width 380 pt, horizontal scrolling inside the page when
     the window is narrower). Equal widths, or flexible = draggable dividers between panes (not persisted).
     Content beyond one page goes to further pages, switched with a page control in the header and
     Cmd+Opt+Left/Right. Each pane: name, status, project, tokens, cost, Stop, Close column, terminal. Content =
     the active layout's source rule, plus sessions added by drag (inserted at the drop position) or "Open as
     column beside" (inserted right after the focused pane), minus closed columns (both in memory). In a
     "waiting only" layout a session that stops waiting keeps its pane while it has focus. Saved layouts: name,
     source (all open / one group / waiting only), columns, rows, equal widths; save, pick, rename, delete.
   - Overview: totals line (open, and counts by status), one column per section of the chosen grouping (Group /
     Project / Status) with a subtitle (sessions, projects) and, for groups, a Stop group button; cards with name,
     tokens, project, status with duration, last activity line (`Tool(summary)`, waiting reason with the command
     or question, error text or the first line of Claude's last answer); "Only waiting" filter; "New session"
     (folder panel); "New group"; click opens the session in Tabs.
   - An ended session stays in its tab, pane and card with its final status until closed; its Stop is disabled.
7. **Right sidebar:** group panel for the selected session's group (Ungrouped: its counts, All side by side,
   Stop all): status counts, "All side by side",
   "Stop group". Collapsible (Opt+Cmd+B) to a rail with the counts. "Stop group" (panel, overview column) and
   "Stop all" (group menu) are one action with one confirmation.
8. **Context menus:** session: Rename (F2), Move to group >, Open as column beside, Stop, Close. Group: Rename,
   Colour >, Move up (Opt+Up), Move down (Opt+Down), All side by side, Stop all, Dissolve (sessions move to
   Ungrouped). Stop ends the process with SIGTERM; a stopped session shows as done, never as error. Stop and
   Close of a live session and Stop all ask first; Close of a live session then stops and removes it at once,
   Close of an ended session removes it. After Close the next session in sidebar order is selected, else the
   previous, else none. F2 works while the sidebar has focus; with a terminal focused, rename goes through the
   context menu (a focused terminal gets non-Cmd keys).
9. **Drag:** sessions drag (custom type, never plain text) from sidebar rows and overview cards onto group headers,
   overview columns and the side-by-side area.
10. **Quit and window close** ask once, naming how many sessions are live (plural forms in en and de).
11. **Persistence:** `~/Library/Application Support/Stellwerk/workspace.json` (versioned JSON, atomic write,
    debounced save and save on quit; an unreadable file is renamed to `workspace.json.broken-<timestamp>` and
    defaults are used). Holds groups, saved layouts, active layout, arrangement, sort mode, overview grouping,
    sidebar collapse states. Pending changes are flushed synchronously on quit. Two app instances: last writer
    wins (accepted).
12. **Tool summary:** the helper derives `tool_summary` from `tool_input` (Bash `command`, Read/Edit/Write/
    `file_path`, NotebookEdit `notebook_path`, Grep/Glob `pattern`, WebFetch `url`, Task/Agent `description`,
    AskUserQuestion first question; first line, at most 120 bytes) and still drops `tool_input` itself. The
    tracker keeps the last activity per session; summaries live in memory only, never persisted or logged.
13. **Localization:** every new string in en and de; counted strings in `Localizable.stringsdict` (one/other).

## Out of scope

- Plus menu, new project dialog, independent sessions under `~/claude-sessions`, groups from folders, settings
  screen, first start screen (M3). The "Independent" section of the design is not built.
- "Waiting for you" column, notifications, Dock badge, limit resume, Pause / Resume / Pause all, the
  side-by-side rail actions "pause/stop all visible" (M4).
- History, restore after restart (also of session membership and names), changes view, worktree warning and
  "Move to own worktree", "Restart" (resume) (M5).
- "Change mode" in the session menu: it would send keystrokes the user did not type (hard limit); not built.
- Native input field in panes, permission buttons, git branch in the header (agreed deviations / later).
- Discovering sessions not started by Stellwerk.

## Acceptance criteria

- [x] Several sessions run at once; each shows its own terminal and status; a hook of one session never changes
      another (router test with interleaved messages of three tokens). A new session started in any arrangement
      starts its PTY.
- [x] One `claude agents --json` call per tick serves all sessions; tests: pid-to-status mapping and dispatch to
      tokens for several sessions, unknown pids and sessions without pid ignored, interval choice
      (running/waiting 2 s, done 5 s, none = no call).
- [x] Stop shows the session as done, not error (tracker test: stop request + exit 143 -> done; exit 143
      without request -> error).
- [x] Session name follows the rule user name > Claude Code title > folder name; title parser tests with the
      strings recorded in T0 (idle glyph, spinner glyph, generic title, empty).
- [x] Sidebar sorts by Groups, Projects and Status with section counts and search; tests for section building
      (order, Ungrouped last, status order, duplicate project labels, search on name/project/group, diacritics).
- [x] Groups: create, rename, colour, move up/down, dissolve, move session (menu and drag); tests for each
      mutation including dissolve moving members to Ungrouped and reorder at the edges.
- [x] Selection rules tested: after close, next/previous with wrap over the visible order, group of a new
      session; removing a session purges membership, user name, added and closed.
- [x] Workspace store: round trip, unknown enum values and unknown `activeLayoutID` fall back to defaults, missing file = defaults, unreadable file renamed and defaults used, unknown
      future version not overwritten silently (tests); file lives only under Stellwerk's Application Support
      folder.
- [x] Tabs, Side by side (8 panes at once, 12 columns max, rows, equal widths) and Overview work; saved layouts
      resolve by rule (tests: all open / group / waiting only with sticky focus, paging with at most 12 panes,
      closed and added columns, insert positions); dissolving a group turns every layout on it into all open.
- [x] Both sidebars collapse and expand (Cmd+B, Opt+Cmd+B) and keep their state across a restart.
- [x] Session and group context menus offer exactly the items of scope 8; Stop/Close/Stop all confirm when a
      session runs.
- [x] Helper forwards `tool_summary` and still drops `tool_input` (envelope tests per tool, truncation, unknown
      tool = no summary); the overview card line shows it.
- [x] Dropping a dragged session onto a terminal sends nothing to the PTY (developer's manual checks).
- [x] Every new UI string exists in en and de, incl. the stringsdict plurals (LocalizationTests green).
- [x] Green `VERIFY_LEVEL=quick node .claude/verify.js` for the final tree.
- [x] App-level tests (`StellwerkAppTests`) cover the wiring in `AppModel`, `SplitModel` and `WorkspaceModel`:
      new session per arrangement, group of a new session, rename, move and dissolve, tab order with wrap,
      layout pick/edit/save and restart round trip through the store, stop/close with confirmation and the
      selection afterwards, the menu items offered, flush on quit (plan T5).
- [x] End-to-end test with a stub `claude` (no real Claude Code, no tokens): two sessions launched through the
      real PTY, helper and socket; the title becomes the name; hooks drive waiting; a probe answer of idle for one
      pid turns only that session to done; Stop ends as done (plan T5).
- [x] Manual checks that need real windows, mouse and Claude Code passed (developer, recorded in
      docs/m0-spike.md): drop on a terminal types nothing, Ctrl+Tab and F2 with a focused terminal, dividers
      usable and terminals intact after arrangement switches, 8 busy sessions, real Claude title.

## Post-merge checks

- One full `node .claude/verify.js` run on `main` (no CI) when the session's work there is done.

## Open questions

None.
