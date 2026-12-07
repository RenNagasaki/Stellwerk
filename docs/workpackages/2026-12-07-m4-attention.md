# M4: attention (waiting column, notifications and Dock badge, limit and auto resume, pause and resume)

Implementation plan: [2026-12-07-m4-attention](../plans/2026-12-07-m4-attention.md)

## Goal

With many sessions running, the user must not have to watch them. Stellwerk shows every session that waits for
the user in one list, tells the user through macOS notifications and the Dock badge when something needs them,
shows when a session hit the usage limit and continues it after the limit window resets, and lets the user pause a
session after its current turn and resume it (and every other ended session) later with `claude --resume`. This is
milestone M4 of docs/ROADMAP.md; all four M4 roadmap tasks are ticked by this plan.

## Starting point

- M3 on main (37e4a83). `SessionStatusTracker` already knows `paused` (set when the process exits after
  `requestPause()`, which nothing calls yet) and `limit(resetsAt:)` (from `StopFailure` `rate_limit`, reset nil,
  or a status line window at 100 % with its reset time). `SessionController` launches exactly one process per
  session: `claude --session-id <token> --settings <file>`, token = routing key of the bridge = Claude Code session
  id of the first launch. An ended session can only be closed.
- `AppSettings.notifications` (`waiting`, `done`, `error`, `limit`, `sound`, `autoResume`) is stored in
  `workspace.json` version 2 and edited in the settings sheet; nothing reads it yet.
- The right panel shows the selected session's bucket (counts, All side by side, Stop group). The sidebar limit
  card shows the account's 5-hour and weekly windows from the newest status line.
- Claude Code facts (m0-spike.md): `--resume <id>` works after the process ended, also from another folder;
  SIGTERM exits with 143 and `SessionEnd` `other`; `/clear` gives a new `session_id` in the same process; a usage
  limit as `StopFailure` `rate_limit` is "not checkable" until a limit is hit (fallback: a window at 100 %).
- Decisions of this session (developer, 2026-12-07): pause and resume send no keystrokes (pause = SIGTERM at the
  end of the turn, resume = new process with `--resume`); auto resume after the limit relaunches with `--resume
  <id>` and a fixed continue prompt as argument; Resume is offered for every ended open session; notifications
  only while the app is not active; the waiting list sits at the top of the right panel, covers all sessions and
  offers only "Open".

## Scope

1. **Launches per session.** A session (one row, one stable session token for UI, layouts, membership and user
   name) can have several launches one after another. Each launch has its own launch token (routing key of the
   bridge, name of its settings file); the first launch token equals the session token and is passed as
   `--session-id`. A later launch runs `claude --resume <claude session id> --settings <file> [<prompt>]` in the
   session's folder, without `--session-id`; the Claude Code session id is the tracker's current one at the end of
   the previous launch (follows `/clear`). Messages of an older launch are dropped (its token is unregistered).
   The terminal view is replaced by a fresh one for each launch.
2. **Pause** (session context menu, session header button, group panel and group context menu "Pause all"):
   - process idle (status done, limit or error while the process runs): the process ends at once (SIGTERM) and the
     session becomes "paused" (a launch that is still starting first waits for Claude Code's session start);
   - status running or waiting: a pending pause; the header and rows show "pausing after this turn"; the process
     ends with SIGTERM as soon as the turn is over (status done, limit or error from a hook or from the activity
     probe; the process ends only after the activity probe reports idle after the last hook, so a `Stop` hook that
     continues the turn is not cut), then "paused"; "Don't pause"
     withdraws a pending pause; Resume, Continue now or Stop withdraw it too (the later action wins); a crash or
     exit the pause did not cause still shows as error or done;
   - pause is disabled for a session without signals (no hooks: Stellwerk cannot tell an idle prompt from a fresh
     turn);
   - Stellwerk sends no keystrokes for pause, resume or auto resume.
3. **Resume** (session header button and context menu "Resume" on every ended session that is still open: paused,
   error, done after exit; group panel and group context menu "Resume all" for the paused sessions of the
   bucket): a new launch per scope 1 with `--resume` and no prompt. When the current Claude session id never had a
   prompt (e.g. a session that ended before its first prompt, or `/clear` and then exit), or an earlier resume of
   that id failed (error exit before Claude Code started the session; not a pause, stop or close), the button reads "Restart" and the new launch uses a new
   `--session-id` instead. A next launch that cannot start (no `claude` on the PATH, settings file not written)
   shows the launch problem and keeps the status. The session keeps its row, group, user name and position in
   layouts; a single Resume selects it and makes it visible (Tabs: selected; side by side: inserted after the
   focused column if not shown; Overview: opened as a tab); Resume all changes neither selection nor layout. Closing a session or quitting during a pending relaunch never starts a
   new process.
4. **Limit display and auto resume:**
   - a session in `limit` shows "Limit · resets <time>" (time of the exhausted window: the status reset, else the
     latest reset among the account windows at 100 % in the newest snapshot), "Limit · resumes <time>" when it
     will be resumed automatically, "Limit" when no reset is known;
   - the session view shows a notice bar while in `limit`: the reset time, "Continue now" and, when auto resume
     applies, "Don't resume automatically" (per session, in memory; "Resume automatically" turns it back on);
   - with "Resume automatically after the limit" on, every session whose turn the limit interrupted (a
     `StopFailure` `rate_limit`, or a window at 100 % during a turn that then ended without `Stop`; such a turn
     ends in `limit` with the reset seen during the turn), that is still
     in `limit` with a running process, has no pending pause and is not opted out, gets a relaunch 60 s after its reset time: SIGTERM, then a new launch with
     `--resume <id>` and the localized continue prompt (`resume.continuePrompt`) as argument. "Continue now" does
     the same at once. A session is resumed automatically at most once per reset time; no reset known -> no auto
     resume. An idle session that the account-wide window turns into `limit` only shows the limit text; "Continue
     now" is offered only for interrupted sessions. Auto resume never changes the selection or the arrangement;
   - without signals (bridge unavailable) there is no limit status and no auto resume;
   - the check runs on every status change and every 30 s while a session is in `limit`, so a Mac that slept
     past the reset resumes on wake.
5. **"Waiting for you" list** (right panel, above the bucket block, design `Main.dc.html`): header "Waiting for
   you · N", one row per waiting session of all buckets, oldest wait first: name, wait reason (tool and summary,
   question, input), "waiting · 2 min"; the row of the session currently shown reads "Open in terminal", every
   other row has "Open" (selects the session and makes it visible like a sidebar click). No allow/deny buttons
   (agreed deviation: Claude Code's TUI stays the only place to answer). With zero waiting sessions the header
   shows 0 and "No session needs you." The panel shows the list also when no session is selected. The collapsed
   right rail shows the waiting count as a badge.
6. **Dock badge:** the number of waiting sessions; no badge at 0. Always on (not tied to a notification switch).
7. **Notifications** (macOS, `UNUserNotificationCenter`), only while Stellwerk is not the active app, each kind
   only when its switch is on, with the default sound when "Play sound" is on:
   - waiting: "<name> waits for you", body = wait reason; delivered when a session enters `waiting`, removed
     from the Notification Center when it leaves `waiting`;
   - done: "<name> is done", body = the turn's last answer line and the turn duration (since the prompt); when a
     turn ends while the process keeps running (also the last turn before a pending pause ends the process),
     never for the end of the process itself;
   - error: "<name> stopped with an error", body = failure text; not for exits the user or Stellwerk requested;
   - limit: one shared notification, replaced on every change: "Limit reached · N sessions", body "They resume
     automatically at <time> when the window resets." (auto resume on, reset known) or "Continue them from
     Stellwerk once the window resets."; action "Don't resume automatically" (opts out all sessions now in
     `limit`) when auto resume applies;
   - a click on a notification activates Stellwerk and opens the session (limit: the oldest limited session); a
     click for a session that was closed meanwhile only activates the app; closing a session removes its
     notifications and updates the badge and the limit notification;
   - authorization is requested at start when at least one of the four kinds is on and again when Save turns one
     on; when it is denied the notification section of the settings shows "Notifications are turned off for
     Stellwerk in System Settings." with "Open System Settings". Builds without a bundle (tests, `swift run`) never
     touch `UNUserNotificationCenter`.
8. **Strings**: every new string in `en` and `de`; counted strings ("N sessions" in the limit notification,
   waiting count) in `Localizable.stringsdict`.

## Out of scope

- History of closed sessions and restore after an app restart (M5); a paused session is lost on quit as today.
- Allow/deny or answer buttons in notifications or the waiting list (hard limit: no native replacement of the TUI).
- Keystrokes of any kind into a terminal.
- GUI automation of the manual checks (backlog), the full localization pass (M6), the re-check of the real limit
  signal (M6 task, stays open unless a limit is hit during this work).
- New persisted fields: the per-session auto resume opt-out and launch state live in memory; `workspace.json`
  stays version 2.

## Acceptance criteria

- [x] T0 checks recorded in `docs/m0-spike.md` ("M4 T0" table, dated, Claude Code version): resume after SIGTERM
      at idle keeps the conversation and the `session_id`, the hooks of a resumed launch (`SessionStart` source),
      `--resume <id> "<prompt>"` submits the prompt in interactive mode, `--resume` of a session that never had a
      prompt, `--resume` after `/clear` with the new id, SIGTERM right after `Stop`, a blocking `Stop` hook, and
      notification permission and delivery for an ad hoc signed probe bundle including a rebuild.
- [x] Each launch has its own launch token; a hook or status line message of an earlier launch of the same session
      changes nothing (app test).
- [x] Pause while running: the process gets SIGTERM only after the turn ends (Stop hook, or idle from the activity
      probe), status `paused`; "Don't pause" before that keeps it running (core and app tests).
- [x] Pause while idle ends the process at once and shows `paused`; pause in `limit` too; pause is disabled
      without signals (app test).
- [x] A later Resume, Continue now or Stop withdraws a pending pause; closing a session or quitting during a
      pending relaunch starts no process (core and app tests).
- [x] Resume of a paused, errored and exited session starts `claude --resume <current session id> --settings ...`
      without `--session-id` in the same folder, the row keeps token, group, user name and layout position (app
      test with the stub `claude` recording its arguments); after `/clear` and a prompt the new id is used; a
      session whose current id had no prompt, or whose last resume ended before `SessionStart`, restarts with a new
      `--session-id`; a next launch without `claude` shows the launch problem (app tests).
- [x] "Pause all" and "Resume all" act on the bucket's live respectively paused sessions only (app test).
- [x] Limit reset from the status or the newest account snapshot (core test); texts "resets <time>", "resumes
      <time>" (reset + 60 s), plain "Limit" (app test, Europe/Berlin).
- [x] Auto resume: relaunch with `--resume <id>` and the continue prompt 60 s after the reset, not before, not
      when opted out, not when the setting is off, not for paused sessions or a pending pause, not for an idle
      session the account window turned into `limit`, at most once per reset time; selection unchanged;
      "Continue now" at once (core planner tests and app test with an injected clock and tick).
- [x] Waiting list: all waiting sessions across buckets, oldest first, "Open" selects and shows the session,
      count in the rail; Dock badge equals the waiting count and is cleared at 0 and on close (app tests with
      fakes).
- [x] Notification policy: one notification per entry into waiting, removal on leaving, done only for a turn end
      with a running process, no error for requested exits, one shared limit notification with the current count,
      nothing while the app is active, nothing for a switched-off kind, sound per switch (core tests); a click
      opens the session, a click for a closed session only activates, closing removes the session's
      notifications (app tests with a fake notifier).
- [x] Authorization requested at start only when a kind is on and after Save turns one on; denied state shows the
      settings hint (app test with a fake notifier).
- [x] No keystroke is written to any PTY by Stellwerk (search of the final diff for `send(`, `process.send`,
      `insertText` and `write(` on `LocalProcess` or terminal views shows no new call).
- [x] New strings in `en` and `de`, counted ones in the stringsdicts; `LocalizationTests` green.
- [x] `VERIFY_LEVEL=quick node .claude/verify.js` green on the plan branch.
- [x] Manual checks with the bundled app recorded in `docs/m0-spike.md` ("M4 manual checks"): notification
      permission and delivery for the ad hoc signed app, click opens the session, Dock badge, pause after a real
      turn, resume of a paused and an exited session, waiting list with real permission prompts. Accepted by the
      developer as not run, named there: permission after a rebuild with a changed binary (re-checked with the
      signed build, M6) and the limit notice in the bundle (app tests with status line fixtures only).
- [x] docs/README.md, CLAUDE.md (keystroke exception removed from the hard limits) and docs/ROADMAP.md updated
      (all four M4 tasks ticked); m0-spike.md pitfall about pause/resume keystrokes corrected.

## Post-merge checks

- Full `node .claude/verify.js` on `main` green (no CI: one full run when the session's work on `main` is done).

## Open questions

None.
