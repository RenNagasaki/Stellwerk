# Automatic workspace restore and quit check for working sessions

Implementation plan: [2026-12-10-auto-workspace-restore](../plans/2026-12-10-auto-workspace-restore.md)

## Goal

Stellwerk comes back exactly as it was left: on every start, after a clean quit and after a crash alike, the open
sessions reappear in their order, with their groups, names and side-by-side columns, and the selected session is
selected again. Sessions that were running continue at once; paused and ended rows come back as they were. No
"Restore all" step. Quitting asks only while sessions are actually working.

Terms: an **open row** is one session row as saved (`OpenSession`, kept in `sessions.json` `openRows`). A
**dormant row** is a restored row without a launch yet: status badge, a placeholder in place of the terminal and
Resume/Restart (or Continue now for a limit row); its first launch starts on that action. A session is **working**
when `tracker.isWorking` holds (process runs and status `running`, a subagent of it runs, or the activity probe
reports `busy`, also for a background shell or monitor: developer decision 2026-12-10); "live" keeps meaning
"process runs".

## Starting point

- `SessionArchiveModel` keeps `sessions.json` (version 1): `currentRun` is rebuilt on every session event and saved
  (0.5 s quiet, 2 s at the latest); at start `beginRun` moves it into `restoreOffer` and the history screen offers
  "Restore all / Select... / Discard" (`AppModel.restore(ids:)`, `RestoreTests`). `pruneSnapshots(removeCurrent:
  true)` at start keeps only snapshot folders referenced by the archive.
- `SessionController.record` returns nil for a row with no prompted conversation outside the history, so such rows
  are not in `currentRun` and are lost on restart.
- Memory only today: membership, user names, Claude titles, clear-record bookkeeping (`archivedSessionIDs`), auto
  resume opt-outs (`AttentionCenter.optedOut`), side-by-side `SplitColumns`, the temporary layout, the "all open"
  layout's columns and rows, the page, the sticky pane, the selection. `workspace.json` already keeps groups,
  saved layouts, the active layout and the arrangement.
- Every `SessionController` launches at init; views treat a missing terminal view as a launch failure;
  `canResume` needs a launch. A limit-interrupted row keeps its process alive (`canContinueNow` needs it);
  `LimitResumePlanner` (Core) only plans for running processes.
- `AppDelegate.confirmEndingSessions` asks before quit and window close whenever any process runs
  (`AppModel.liveCount`); its keys `quit.title`, `quit.message` ("ends %ld processes"), `quit.restoreHint` ("can be
  restored") exist. Subagents are not tracked (`SubagentStart`/`SubagentStop` are not subscribed, `agent_id` is not
  parsed on any hook).

## Scope

- `sessions.json` version 2: `openRows` holds the open rows in session order (the version 1 key `currentRun` is
  only read, into the offer), `currentView` the view state
  (`RunView`: selected token, split columns added/closed, temporary layout, "all open" layout, page, sticky token),
  `pendingRestore` the previous run until its rows exist again. `OpenSession`: session token, a `SessionRecord`
  (id = token, optional resume id, folder, outcome, last
  activity, conversation start), `lastPid`, `wasRunning`, `isPrompted`, `pausePending`, `limitInterrupted` + `limitResetsAt`
  (taken from `LimitTiming` at save time), `autoResumeOptedOut`, `claudeTitle`, `archivedSessionIDs`, row start
  (`since`). `endedAt` of an open row is the tracker's `statusSince` (stable between events), so an unchanged
  snapshot never saves. A version 1 file keeps today's behaviour once: its `currentRun` becomes the restore offer.
- `beginRun` moves the previous run into `pendingRestore` (encoded, counted in `snapshotIDsInUse`, so the start
  prune keeps its baselines); only `restoreApplied` clears it, in the same mutation that writes the new open rows
  and view. While restoring, neither the snapshot writer nor
  `shutdown` touches `currentRun`/`currentView`/`pendingRestore`: a quit or crash before the rows exist keeps them
  for the next start.
- Restore rules per row (developer decisions 2026-12-10, completed by the plan review):
  - process ran, `pausePending` -> dormant `paused`;
  - process ran, status `limit` with an interrupted turn -> dormant `limit(resetsAt)` (interrupted): Continue now
    and auto resume start its first launch with `--resume <id>` and the continue prompt;
  - process ran otherwise -> launch at once: `--resume <id>` with its baseline when it has a resumable id, otherwise
    (unprompted) a plain launch in the same folder;
  - process had ended -> dormant: outcome `paused` -> `paused`, every other -> `ended` (an unprompted one offers
    Restart, a prompted one Resume); the saved outcome, last activity and start stay in its record;
  - a launching row whose id `claude agents --json` shows running outside Stellwerk is not started; an entry whose
    pid is the row's saved `lastPid` (a process of the previous run still exiting) is checked once more after 2 s
    and counts only if it still runs; prompted ->
    restore offer, unprompted -> dropped; folder gone: prompted -> history, unprompted -> dropped;
  - Resume, Continue now and auto resume of a dormant prompted row check `claude agents --json` first like a history Resume and does not start
    an id running elsewhere (the placeholder names the pid);
  - rows keep their session token (order, membership, user name, Claude title, opt-out, split columns and selection
    apply unchanged); every row gets a fresh launch token (its tracker, dormant or not, is registered under it and only it
    is in `launchIndex`), so messages of a process that outlived a crash
    are dropped; restored rows are not revealed one by one (their PTY starts through the 1 s safety net);
  - selection: the saved one, else the first restored row in session order; the main screen stays on the sessions
    unless nothing was restored and an offer exists (today's rule).
- Start: while the restore runs (`isRestoring`, from `start()` until applied) the start screen does not show and
  every start, history and offer action is disabled; `AttentionCenter` gets the opt-outs and one refresh after the
  rows exist (badge, dormant limit timers).
- Saving: one observation-driven snapshot of exactly the fields of `OpenSession`/`RunView` (rows, order, status,
  process state, membership, user names, titles, opt-outs, split state, page, sticky token, selection) through
  `archive.update`, same debounce; `shutdown` writes and flushes as today.
- Quit and main window close ask only when at least one session is working; no dialog otherwise. The existing quit
  keys are reworded (en, de): the count is the working sessions, their current turn stops, every session comes back
  on the next start, the cut turn is not continued by itself.
- Subscribe `SubagentStart` and `SubagentStop` (recorded fixtures, m0-spike entry); parse `agent_id` on every hook.
  A hook with `agent_id` changes the main status only for waiting (permission, question, elicitation), not to
  `running` after the main `Stop`; when such a wait ends the row returns to the status it had before it (no second
  done notification). Running subagent ids are also cleared by the signal T0 finds for a subagent that ends
  without `SubagentStop` (probe `idle` after the last subagent hook, or the interrupt hook), unless T0 shows the payloads lack `agent_id` (then the plan is amended and
  needs a new OK).

## Out of scope

- Token and cost figures of a dormant row: they appear after its first launch (cost cannot be restored at all).
- A crash-loop guard (developer decision: restore after a crash like after a quit).
- Staggering many launches at start; all running rows launch at once.
- A failed `--resume` of a launched row behaves as any failed resume today (unresumable, error status, notification
  rules unchanged).
- A pending move into a worktree (`pendingMoveFolder`/`nextLaunchFolder`) is not carried over: the row comes back in
  its old folder with its baseline; the created worktree stays on disk.
- Group demotion by the start scan applies to restored rows as it does to the offer today.
- Restoring design windows, the history selection, search text, sidebar focus.
- Changing the restore offer screen itself; it stays for leftovers and for version 1 files.
- A second app instance restores nothing (no lock, empty archive), unchanged. An older build opens a version 2 file
  read-only (existing newer-version rule).

## Acceptance criteria

- [x] After a quit with a running prompted row, a running unprompted row, a row with a pending pause, a
      limit-interrupted row, a paused row, an ended prompted row and an ended unprompted row, the next start shows
      the same rows in the same order with the same groups, display names (user name or Claude title) and "since",
      without the history screen: running prompted launched with `--resume <id>` and its baseline, running
      unprompted launched plainly in its folder, pending pause and paused as dormant paused, limit as dormant limit
      with its reset, ended rows as dormant ended (app test with stub `claude`).
- [x] The same holds after a crash (archive saved by the debounce only, no `shutdown`) (app test).
- [x] A quit and a crash during the restore (before the login environment loaded) keep every row and its baseline
      snapshot folder for the next start (app test).
- [x] Resume on a dormant paused row launches `--resume <id>` with the saved baseline; Restart on a dormant
      unprompted ended row launches `--session-id <new>`; Continue now / auto resume (injected clock, reset + 60 s)
      on a dormant limit row launches `--resume <id>` with the continue prompt; a dormant row whose id runs elsewhere
      does not launch on Resume (app tests).
- [x] Closing a dormant row before any launch puts a history entry with its resume id, outcome, last activity and
      conversation start (app test); an in-terminal `/resume` after a restore still takes a clear record out of the
      history (restored `archivedSessionIDs`) (app test).
- [x] Dormant rows show their status badge and a placeholder with the action, never the launch problem area
      (presentation test); they are left out of the sidebar history (app test).
- [x] Side-by-side added and closed columns, the temporary layout, the "all open" layout's columns and rows, the
      page, the sticky pane and the selected session are the same after the restart; a selection that was not
      restored falls back to the first restored row (app tests).
- [x] A launching row whose id runs elsewhere lands in the restore offer and is not started; a row whose folder is
      gone lands in the history (prompted) or disappears (unprompted) (app test).
- [x] A restored first launch uses a launch token different from the session token; a bridge message with the old
      token is ignored (app test).
- [x] While restoring, start commands, history and offer actions are disabled and the start screen is not shown
      (app test with a held environment).
- [x] A version 1 `sessions.json` with `currentRun` records opens with them in the restore offer (Core test).
- [x] Every change of order, membership, user name, title, opt-out, split columns, layouts, page, sticky pane or
      selection reaches the saved archive within the debounce without a status event; a status line refresh that
      changes nothing saved causes no save (app tests).
- [x] Quit: `QuitAlert.texts(working:)` is nil for 0 and names 1 and 2 in en and de; with only idle, waiting,
      paused, ended or dormant rows no dialog; one `running` row plus one idle row with a running subagent count 2;
      `SubagentStop` of the last subagent ends working; an internal agent (`agent_type` "") never counts (Core and
      app tests).
- [x] `SubagentStart`/`SubagentStop` and a subagent tool hook recorded from a real run are fixtures; the behaviour
      of background subagents, their tool hooks and `claude agents --json` meanwhile, and whether a `claude` child
      survives a killed parent, are in `docs/m0-spike.md`.
- [x] New and changed strings in en and de; localization tests green.
- [x] `docs/README.md`, `CLAUDE.md` and `docs/release-testplan.md` (new section "Automatic restore (M7)") describe
      the new behaviour; roadmap task ticked.
- [x] Green `VERIFY_LEVEL=quick node .claude/verify.js` on the final tree.

## Post-merge checks

- One full `node .claude/verify.js` on `main` in the main checkout (no CI mode).
- Manual release-testplan section "Automatic restore (M7)" with the built app (developer).

## Open questions

None.
