# Stellwerk
<!-- developer-index: v1 -->
As of: 2026-12-05

- **Product:** native macOS app to start, watch and group many Claude Code CLI sessions (open source, AGPL-3.0).
- **Users:** developers running many `claude` sessions in parallel across projects.
- **Stack:** Swift 6 / SwiftPM, macOS 15+; SwiftUI app and SwiftTerm terminal follow in M1.
- **System boundary:** launches only the installed official `claude` CLI; observes it through documented hooks
  and the status line command ([docs/m0-spike.md](docs/m0-spike.md)). No other external system.

## Units

| Unit | Purpose |
|---|---|
| `.` | SwiftPM package: `StellwerkCore` (testable logic: hook and status line parsers) and `StellwerkCoreTests` |

## Commands

- `node .claude/verify.js`: `swift build --build-tests` then `swift test` with jobs capped at 80 % of the cores.
- No CI yet.

## Conventions

- Code, comments, docs in English; UI localized German and English (M6).
- Tests use Swift Testing (`import Testing`); fixtures are payloads recorded from a real Claude Code run, paths anonymized.

## Hard limits (open source)

- Starts only the official `claude` CLI. Never reads, stores or sends login tokens; never calls Anthropic endpoints.
- Never writes the user's Claude Code configuration. Per-session hooks go in via `--settings <json>`; the status
  line is wrapped, the user's own one keeps running.
- No telemetry. "Not affiliated with Anthropic" notice; no "Claude" in app name or logo.
- No native replacement of Claude Code's TUI (no own input field or permission buttons): the terminal is the source of truth.
- Never send keystrokes the user did not type, except the pause/resume flow.

## Docs

- [docs/README.md](docs/README.md): overview and code routing
- [docs/ROADMAP.md](docs/ROADMAP.md), [docs/project.yml](docs/project.yml): milestones M0-M6
- [docs/m0-spike.md](docs/m0-spike.md): which signals Claude Code provides and how sessions are observed
- [docs/design/](docs/design/): UI design (11 screens, `.dc.html` sources of the design canvas; reference only)

## Important for working in the repo

- No-go: `.build/`, `.swiftpm/` (generated).
- New hook event or status line field: extend the parser in `Sources/StellwerkCore/`, add a recorded fixture test.
- A behaviour that depends on Claude Code: verify it against a real `claude` run first and note it in `docs/m0-spike.md`.
