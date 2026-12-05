# Stellwerk
<!-- developer-index: v1 -->
As of: 2026-12-06

- **Product:** native macOS app to start, watch and group many Claude Code CLI sessions (open source, AGPL-3.0).
- **Users:** developers running many `claude` sessions in parallel across projects.
- **Stack:** Swift 6 / SwiftPM, macOS 15+, SwiftUI app with an embedded SwiftTerm terminal.
- **System boundary:** launches only the installed official `claude` CLI; observes it through documented hooks
  and the status line command, plus `claude agents --json` as activity probe ([docs/m0-spike.md](docs/m0-spike.md)).
  No other external system.

## Units

| Unit | Purpose |
|---|---|
| `.` | SwiftPM package: `StellwerkCore` (all testable logic), `Stellwerk` (SwiftUI app, `Sources/StellwerkApp`), `stellwerk-bridge` (hook and status line helper), `StellwerkCoreTests` |

## Commands

- `node .claude/verify.js`: build, `swift test`, bundle into `.build/verify-app`, `codesign --verify`, helper smoke.
  Jobs = 80 % of the cores, or `VERIFY_JOBS` (parallel agents split the cap).
- `tools/make-app.sh`: builds `dist/Stellwerk.app` (release, ad hoc signed); `STELLWERK_CONFIG`, `STELLWERK_APP_DIR`.
  The bundle ID lives only in `Support/Info.plist` (privacy gate allow entry); the script forces a relink when it changes.
- No CI yet.

## Conventions

- Code, comments, docs in English. Every new UI string in `Support/en.lproj` and `Support/de.lproj` (a test keeps the
  keys equal and used); M6 is the full localization pass. No SwiftPM resources in the app: strings come from `Bundle.main`.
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
- [docs/workpackages/](docs/workpackages/), [docs/plans/](docs/plans/): active work packages and implementation plans (plan-cli)
- [docs/design/](docs/design/): UI design (11 screens, `.dc.html` sources of the design canvas; reference only)

## Important for working in the repo

- No-go: `.build/`, `.swiftpm/` (generated).
- New hook event or status line field: extend the parser in `Sources/StellwerkCore/`, add a recorded fixture test.
- A behaviour that depends on Claude Code: verify it against a real `claude` run first and note it in `docs/m0-spike.md`.
- Status rules live in `SessionStatusTracker`; hooks miss interrupts and rejected permissions, so the app reconciles
  with `claude agents --json` (applied only 3 s after the last hook). Route messages by launch token, never by
  `session_id` (`/clear` changes it).
- Hooks are registered in exec form; the status line command is shell-quoted. The helper never blocks `claude`
  and never prints for hooks.
