# Stellwerk documentation
As of: 2026-12-06

Documentation lives in the repo and is derived from the code. When code and docs disagree, the code wins and the docs are fixed.

## Contents

| Document | Content |
|---|---|
| [ROADMAP.md](ROADMAP.md) | Milestones M0-M6 |
| [m0-spike.md](m0-spike.md) | Signals Claude Code provides (hooks, status line, CLI flags) and the resulting design |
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
mode/model switcher drawn inside it are not built. A per-model weekly limit is not shown (Claude Code does not provide it).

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
```

## Units

**StellwerkCore** (`Sources/StellwerkCore/`): all logic without UI, tested in `Tests/StellwerkCoreTests/`.
Parsers (`HookEvent`, `StatusLineSnapshot`), the shared input types (`Inputs.swift`), the subscribed hook events,
the status model (`Status/`), the bridge between helper and app (`Bridge/`) and launching `claude` (`Launch/`).

**Stellwerk** (`Sources/StellwerkApp/`): the SwiftUI/AppKit app. One window with a header and a SwiftTerm terminal;
`AppModel` owns the socket server and the login environment, `SessionController` one launched session.

**stellwerk-bridge** (`Sources/StellwerkBridge/`): the helper in `Contents/Helpers/`. `hook` forwards a reduced hook
payload to the app and always exits 0 silently; `statusline` forwards the status line JSON, then execs the user's own
status line.

**Bundle** (`tools/make-app.sh`, `Support/`): `Stellwerk.app` with the helper, `Info.plist` (also embedded in the
binary) and the `en`/`de` string files.

## Data flows

1. At start the app reads the user's login environment once, starts the socket server and asks for a folder.
2. It writes a per-session settings file (hooks in exec form, wrapped status line) to its temp folder and starts
   `claude --session-id <token> --settings <file>` in the terminal. The user's own configuration is only read.
   Without a working bridge it starts `claude` without `--settings` and shows "no signals".
3. Each hook call sends an envelope with the launch token and a monotonic stamp; `SessionRouter` routes it to the
   session's `SessionStatusTracker`, which drops stale messages and derives the status.
4. Each status line refresh sends its JSON; `StatusLineSnapshot` yields tokens, cost and limits, shown through
   `HeaderMetrics`. The wrapper then runs the user's effective status line.
5. Every 2-5 s the app asks `claude agents --json` for the session's activity (catches Esc and rejected permissions,
   which fire no hook). The PTY exit ends the session.

## Where is what in the code

| Concern | Location |
|---|---|
| Hook payload parsing | `Sources/StellwerkCore/HookEvent.swift` |
| Status line parsing (tokens, cost, limits) | `Sources/StellwerkCore/StatusLineSnapshot.swift` |
| Subscribed hook events | `Sources/StellwerkCore/SubscribedHookEvents.swift` |
| Status rules, routing, exit mapping | `Sources/StellwerkCore/Status/` |
| Header formatting | `Sources/StellwerkCore/Status/HeaderMetrics.swift` |
| Wire format, socket server and client, envelope | `Sources/StellwerkCore/Bridge/` |
| Settings file and effective user settings | `Sources/StellwerkCore/Bridge/SessionSettings.swift`, `Sources/StellwerkCore/Bridge/EffectiveSettings.swift` |
| Login environment, launch command, activity probe | `Sources/StellwerkCore/Launch/` |
| Helper CLI | `Sources/StellwerkBridge/main.swift` |
| App, window, session, terminal, header | `Sources/StellwerkApp/` |
| UI strings | `Support/en.lproj/`, `Support/de.lproj/` |
| Bundle script and Info.plist | `tools/make-app.sh`, `Support/Info.plist` |
| Tests | `Tests/StellwerkCoreTests/` |
| Check command | `.claude/verify.js` |
