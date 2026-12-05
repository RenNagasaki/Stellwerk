# Stellwerk documentation
As of: 2026-12-05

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
    CLI -->|hook JSON| Bridge[hook helper]
    CLI -->|status line JSON| Wrapper[status line wrapper]
    Bridge -->|local socket| App
    Wrapper -->|local socket| App
    Wrapper -->|runs| UserStatus[user's own status line]
```

## Units

**StellwerkCore** (`Sources/StellwerkCore/`): logic without UI. Today the parsers for hook payloads (`HookEvent`)
and status line JSON (`StatusLineSnapshot`). Tests in `Tests/StellwerkCoreTests/`.

## Data flows

1. The app starts `claude` in a terminal with per-session hooks and the status line wrapper passed via `--settings`.
2. Each hook call sends its JSON to the app; `HookEvent` turns it into a typed event that drives the session status.
3. Each status line refresh sends its JSON to the app; `StatusLineSnapshot` yields tokens, cost and usage limits.

## Where is what in the code

| Concern | Location |
|---|---|
| Hook payload parsing | `Sources/StellwerkCore/HookEvent.swift` |
| Status line parsing (tokens, cost, limits) | `Sources/StellwerkCore/StatusLineSnapshot.swift` |
| Tests | `Tests/StellwerkCoreTests/` |
| Check command | `.claude/verify.js` |
