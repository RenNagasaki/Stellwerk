# M1: one session (app, terminal, hook bridge, status line wrapper, status model, header)

Implementation plan: [2026-12-05-m1-one-session](../plans/2026-12-05-m1-one-session.md)

## Goal

Stellwerk becomes a runnable macOS app that starts ONE Claude Code session in an embedded terminal and shows
what that session is doing: its status (running, waiting, done, paused, error, limit) and a header with tokens,
cost estimate and the 5-hour and weekly usage limits. This is the base every later milestone (many sessions,
attention, history) builds on; the signals were proven in M0 (`docs/m0-spike.md`).

## Starting point

- SwiftPM package with the library `StellwerkCore` (parsers `HookEvent`, `StatusLineSnapshot`) and 23 tests;
  `node .claude/verify.js` builds and tests it. No app target, no bundle, no external dependency.
- M0 spike results: hooks passed via `--settings` add to the user's hooks; `PermissionRequest` fires at once;
  `SessionEnd` does not fire when the process is killed; a `statusLine` in `--settings` replaces the user's one;
  `StopFailure` `rate_limit` is unverified.
- Decisions of this session: folder chosen with an open panel at launch and via File > New Session; bundle ID =
  the developer's sibling-app prefix + `.stellwerk`, written only in `Support/Info.plist`; a freshly started
  session counts as done/ready until the first prompt.

## Scope

1. **Package and bundle:** executable targets `Stellwerk` (SwiftUI app) and `stellwerk-bridge` (helper);
   dependency SwiftTerm (agreed). `tools/make-app.sh` builds `Stellwerk.app` with the helper in
   `Contents/Helpers/`, `Support/Info.plist` (also embedded into the binary), the `.lproj` string files in
   `Contents/Resources`, ad hoc signature. `verify.js` gains the bundle step, a helper smoke step and a
   `VERIFY_JOBS` override for parallel agents.
2. **Embedded terminal:** at app start Stellwerk reads the user's login environment once
   (`$SHELL -l -i -c 'env -0'`, with a time limit), resolves `claude` on that `PATH` and runs
   `claude --session-id <uuid> --settings <file>` directly in a SwiftTerm PTY in the chosen folder, with that
   environment. The terminal is the only input: Stellwerk sends no keystrokes. Without a working bridge `claude`
   starts without `--settings` (unobserved, with a "no signals" notice).
3. **Hook bridge:** the app listens on a Unix socket (mode 0600, per-user temp folder). The generated settings
   file (Stellwerk's own temp file, never the user's configuration) registers report-only hooks that run
   `stellwerk-bridge hook --socket <path> --launch <token>`; the helper forwards a reduced envelope of the
   payload within a fixed time budget, prints nothing and always exits 0, also when the app is gone. Messages
   are routed by the launch token, so `/clear`, `/resume` and forks inside the TUI keep being tracked.
4. **Status line wrapper:** the settings file sets `statusLine` to `stellwerk-bridge statusline ...` and keeps
   the other keys of the user's effective `statusLine` object. The wrapper forwards the JSON, then replaces
   itself (`exec`) with the user's effective `statusLine` command fed with the same stdin. Effective = the
   source that wins in Claude Code's precedence, as confirmed by T0 against the current settings docs (expected:
   managed file > local at the git root > project > user, `$CLAUDE_CONFIG_DIR` honoured). Only the keys
   `statusLine` and `disableAllHooks` are decoded; nothing is written.
5. **Status model** in `StellwerkCore`: a tracker that turns hook events, status line snapshots and the process
   exit into one of running, waiting, done, paused, error, limit, with tests. Rules for interrupts, rejected
   permissions and compaction are fixed from T0's real-run findings before the tracker is built.
6. **Header:** folder, status, tokens, cost estimate, 5-hour and weekly limit (percent and reset time) from
   `StatusLineSnapshot`; values that Claude Code does not deliver are hidden; a "no signals" hint when managed
   settings or `disableAllHooks` take Stellwerk's hooks or status line away.
7. **Localization:** every new UI string in English and German (the project rule for new strings; M6 remains
   the full localization pass).

## Out of scope

- Sidebar, groups, columns, tabs, plus menu, new project dialog, settings screen (M2/M3).
- Notifications, Dock badge, pause and resume flow, limit resume (M4). The tracker has the `paused` state and a
  pause request input so M4 can use it, but no UI triggers it in M1.
- History, restore after restart, changes view, worktree warning (M5).
- More than one session at a time; Developer ID signing and notarization (M6).
- Native replacement of any part of Claude Code's TUI.
- Reading server-managed settings (not readable locally). MDM preferences (`com.anthropic.claudecode`, forced values
  only) and the managed file with its `managed-settings.d/` drop-ins are read, as T0 found them in the settings docs.

## Acceptance criteria

- [x] `node .claude/verify.js` (quick and full) builds all targets, runs all tests, builds `Stellwerk.app` into
      `.build/verify-app` and is green; the bundle contains `Contents/MacOS/Stellwerk`,
      `Contents/Helpers/stellwerk-bridge`, `Contents/Resources/en.lproj/Localizable.strings` and
      `Contents/Resources/de.lproj/Localizable.strings`, and passes `codesign --verify --deep`.
- [x] Helper smoke in verify: `stellwerk-bridge hook --socket <missing path> --launch x` with a hook payload on
      stdin exits 0 within 2 s and writes nothing to stdout. `stellwerk-bridge statusline --socket <missing path>
      --launch x`, isolated from the machine's settings (`CLAUDE_CONFIG_DIR` and cwd in empty temp folders,
      `STELLWERK_MANAGED_SETTINGS` pointing at a missing file): no status line -> exit 0, empty stdout; user
      status line `cat` -> stdout equals the payload; user status line `exit 3` -> exit code 3.
- [x] Unit tests (Swift Testing) with concrete expected values cover every case listed in the plan's
      "Tests to add" section.
- [x] A test iterates the subscribed hook event list and decodes a payload recorded from a real Claude Code run
      for each name to a kind other than `.other`.
- [x] Hard limits checked by grep over `Sources/`, result noted in the audit: no write API
      (`write(to:`, `FileManager.*create`, `FileHandle(forWriting`) on a path built from `.claude/settings.json`,
      `settings.local.json` or `managed-settings.json` (Stellwerk's own `<pid>-<token>.settings.json` in its temp
      folder is allowed); no `send(`/`feed(` call on the terminal view in
      `Sources/StellwerkApp`; no `Keychain`, `SecItem`, `.credentials` reference.
- [x] Smoke run of the bundled app against a real `claude` (driven by the developer or by Claude with computer use),
      each point observed: open panel at launch; Claude Code TUI usable in the terminal; trust dialog in a new
      folder answered by the user; status done -> running -> waiting (permission prompt) -> running -> done;
      `/clear` followed by a prompt still updates the status; header shows tokens, cost and limits; the user's own
      status line still renders inside the TUI; `kill -KILL` of the `claude` process shows error, `/exit` shows
      done. Observations recorded in `docs/m0-spike.md`.
- [x] `CLAUDE.md`, `docs/README.md` and `docs/m0-spike.md` describe the new targets, the bridge, the bundle, the
      localization rule and the status line precedence; the six M1 tasks in `docs/ROADMAP.md` are ticked.

## Post-merge checks

- One full `node .claude/verify.js` on `main` in the main checkout is green (no CI in this repo).
- The privacy gate scan of the tree passes with the bundle ID only in `Support/Info.plist`.

## Open questions

- Precondition outside this repo, to be settled before `claim`: the privacy denylist in the config repo needs an
  `allow-file` entry for the Stellwerk bundle ID in `Support/Info.plist` (like the sibling app). The developer
  adds it or approves that Claude does it from the config repo.
- The tracker rules marked "T0 decides" in the plan are fixed after T0 and shown to the developer before wave 2.
