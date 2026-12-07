# M5: history and changes (history with resume, restore after restart, changes view, same-folder warning and own worktree)

Implementation plan: [2026-12-07-m5-history-and-changes](../plans/2026-12-07-m5-history-and-changes.md)

## Goal

A closed session and a quit of the app no longer lose work. Closed sessions land in a history from which they can
be resumed with their conversation; the sessions that were open when Stellwerk last quit (or crashed) can be
restored at the next start. For every session in a git folder the user can see what changed in its working tree,
since the session started and since the last commit. When two live sessions write in the same working directory,
Stellwerk warns both and offers to move one of them into its own git worktree. This is milestone M5 of
docs/ROADMAP.md; the plan links the first M5 task, and all four M5 roadmap tasks are ticked by this plan.

## Starting point

- M4 on main (a8ea574). `SessionController` owns one session (session token = row identity) and its launches one
  after another; every launch has its own launch token, settings file, terminal view and tracker. The next launch
  goes through `startNextLaunch` -> `prepareLaunch(token:resume:)` with a `ResumeRequest`; Resume/Restart follow
  `canResume` (`promptedSessionIDs`, `unresumableSessionIDs`). The first launch is always
  `claude --session-id <token>`. `folder` is a `let`. `SessionEvent` is emitted only on a status change and on a
  launch.
- Closing a session removes it for good; quitting ends every process and nothing about the sessions is persisted.
  `workspace.json` (version 2) holds groups, layouts, UI state, settings and known projects only; membership and user
  names live in memory. `WorkspaceModel` saves 0.5 s after the last change (trailing debounce).
- The tracker parses `PreToolUse` with the tool name; `Stop` carries `last_assistant_message`; `SessionActivity`
  holds the last tool, wait, answer line or failure, but the tracker clears it on a requested stop and on a
  `StopFailure` `rate_limit`.
- Nothing reads git except `FolderLister` (`.git/HEAD` for the branch). `CommandRunning` / `SpawnCommandRunner`
  runs external commands with a timeout and discards stderr. Folder scans treat a folder holding repos as a group
  candidate.
- Claude Code facts (m0-spike.md): `--resume <id>` works after the process ended, also from another folder;
  `--resume` never together with `--session-id`; `/clear` changes the id; a resume of an id that never had a prompt
  fails with exit 1 before `SessionStart`. `claude --help` (2.1.337) offers `-w, --worktree [name]` for new sessions.
  The development machine has git 2.54 (Command Line Tools) and 2.55.
- Design: `docs/design/Verlauf.dc.html` (history with day sections, filters, restore banner), `Aenderungen.dc.html`
  (changes of a session), `Main.dc.html` (sidebar entry "History", header button "Changes +41 -17", same-folder
  warning bar with "Create own worktree"), `Kontextmenue.dc.html` ("View changes Cmd+D", "Move into own worktree",
  "Close - stays in history").
- Decisions of this session (developer, 2026-12-07): the changes view is read-only and offers only "Open in
  editor" ("Let Claude commit" and "Reset file" are dropped as an agreed deviation); history and the open
  sessions are persisted in a separate `sessions.json` with its own version 1, `workspace.json` stays version 2; an
  own worktree goes to the sibling folder `<parent>/<repo>.worktrees/<name>` on branch `stellwerk/<name>`; the
  same-folder warning appears when two live sessions in the same working directory both had a write tool call.

## Scope

1. **Session archive** (`~/Library/Application Support/Stellwerk/sessions.json`, own version 1, next to
   `workspace.json`): the history (ended sessions, newest first, at most 500 entries, older ones dropped), the
   current run (the sessions open in this app run, kept up to date while the app runs) and the restore offer (the
   sessions of earlier runs not yet restored or discarded, at most 50; older ones move to the history). The archive
   is saved 0.5 s after the last change, at the latest 2 s after the first unsaved change, and on quit; a crash
   loses at most the last 2 s of changes. Load never fails: a missing file gives an empty archive, an unreadable
   one is renamed to `sessions.json.broken-<time>`, a file from a newer version is left untouched and the archive
   runs read-only in memory (same rules as `workspace.json`). One app instance owns the file (an exclusive lock on
   `sessions.lock` for the app's lifetime); a second instance runs with a transient archive and offers nothing to
   restore. `workspace.json` is not changed.
2. **What a session record holds**: Claude session id to resume (the current id when it is resumable per the M4
   `canResume` rule, else none: e.g. `/clear` without a later prompt), folder, working root (scope 8), independent
   flag, group id, user name, display name at the time of recording, last activity (answer line, last tool with
   summary, wait, failure kind and text), outcome (done, stopped, error, limit, paused; "stopped" only when the
   process ended or was closed in the middle of a turn: closing or quitting an idle session after its answer
   records "done"), start of the last run and end time,
   and the changes baseline (scope 7). A session that never got a prompt (signals available, no prompted id) is not
   recorded; without signals a session is always recorded as resumable (M4 rule).
3. **History** (sidebar entry "History" below the groups; a main area screen with the switch "Open sessions |
   History"; design `Verlauf.dc.html`): closing a session ("Close - stays in history") records it; rows in day
   sections "Today", "Yesterday", "This week" (the six days before yesterday, weekday), older by date, newest
   first: name, last line (done: "✓ <answer line>"; stopped: "Stopped during: <tool>(<summary>)", without a known
   tool "Stopped"; error: failure text, else "Exited with code N" / "Ended by signal N"; limit: "Limit reached: stopped at <tool>(<summary>)", without a tool "Limit
   reached"; paused: "Paused"), project label (independent: "No project"), group (or "Independent" / "No group"),
   end time, duration of the last run, outcome label, and "Resume". Filters "Project: all | <project> | No project"
   and "Group: all | <group> | No group | Independent" (in memory). Context menu "Remove from history". Resume
   starts a new row in the recorded folder, group (when it still exists, else Ungrouped for a project session and
   Independent for an independent one) and user name with `claude --resume <id> --settings <file>` as its first
   launch and removes the entry; the session is revealed like a new one (a resume that then fails shows in the row
   as in M4 and is recorded again on close). An entry without a resumable id offers "Start new" (a plain launch in
   that folder; it removes the entry like Resume); an entry whose folder no longer exists shows "Folder missing" and no action. An entry whose Claude
   session id is open in a row already only reveals that row; an id that runs in a process outside Stellwerk
   (`claude agents --json`) is not started and the row says "Runs in another process (pid N)" (Claude Code allows a
   second process on a running id, M5 T0). Resume and Start new are disabled until the login
   environment is loaded.
4. **Restore after a restart**: at start, when the restore offer is not empty, Stellwerk shows the history screen
   with the banner "N sessions were open when Stellwerk last quit. You can reopen them with their conversation.
   Running commands do not continue." and "Restore all", "Select...", "Discard" (disabled until the login
   environment is loaded). Restore starts every chosen record like a Resume from history (same path, order of the
   record list, group, user name, independent flag; records without a resumable id as "Start new"; records whose
   folder is missing move to the history; records whose id runs outside Stellwerk stay in the offer with the same
   note) and selects the first; every restored session starts a process, also one
   that was paused or ended when the app quit. "Select..." opens a sheet with one checkbox per record; records not
   restored by "Select..." and all records of "Discard" move to the history. A record leaves the offer only when
   its session actually started. The quit confirmation says that open sessions can be restored at the next start.
5. **One launch path**: a session whose first launch resumes (history, restore) is a `SessionController` with an
   initial `ResumeRequest`; it goes through the same `prepareLaunch` as every M4 launch. Its launch token is a new
   UUID (the session token of the new row), never `--session-id` together with `--resume`; the resumed id counts as
   prompted, so a later Resume works, and a resume that fails before `SessionStart` makes the next action
   "Restart" (M4 rule).
6. **Changes view** (design `Aenderungen.dc.html`; header button "Changes +A -D" for sessions in a git folder,
   session context menu "View changes" with Cmd+D): a sheet with the session name and project, the subtitle "All
   changes in <working root> since <time>" (it shows the working tree, not only this session's edits) and, when the
   session is or was in a same-folder conflict, "Other sessions wrote here too"; the totals "N files +A -D", the
   switch "Since session start | Since last commit", the file list (path, "new", "deleted", "renamed", "binary",
   +/-), the unified diff of the selected file (first 3000 lines or 2 MB, then "Diff truncated") and "Open in
   editor" (opens the file with the default app for plain text; disabled for a deleted file; folders and bundles
   are revealed in Finder). Read-only; no "Let Claude commit", no "Reset file" (agreed deviation). The header shows
   the totals since session start, without a baseline since the last commit. Outside git the button is hidden and
   the menu item disabled; when git refuses the folder (for example `safe.directory`), is older than 2.45 or the
   repo configures filters in `.git/info/attributes`, the sheet says so. The header totals refresh 3 s after the last `Stop` or write tool call, only for sessions on screen or
   with the sheet open (others refresh when shown), never two computations per session and at most two across all
   sessions at once; the sheet refreshes on open, shows "Updating..." while git runs and an error text when git
   fails or times out. Without signals the totals refresh only when the sheet opens or the session is shown.
7. **Changes baseline without touching the project**: at the start of a session (and at a move into a worktree)
   Stellwerk records a snapshot of the working tree (tracked and untracked, not ignored files) as a git tree whose
   objects go only into Stellwerk's own folder (`Application Support/Stellwerk/snapshots/<id>/objects`, with the
   repo's object database as alternate and a temporary index copied from the repo's index). "Since session start"
   compares that tree with a fresh snapshot, "Since last commit" compares `HEAD` with the fresh snapshot.
   Read-only towards the repo means: no file inside the project folder or its git directory is created, deleted or
   changes content (no index write, no objects, no refs, no lock files, no LFS objects); git's update of the
   modification time of existing object and shared index files (freshening) is accepted. To keep it so, snapshots
   ignore the repo's `.gitattributes`, the user's and the system attributes (no clean filters such as LFS run; line
   ending attributes and `core.autocrlf` do not apply), take no snapshot when the repo configures filters in
   `.git/info/attributes`, never fetch missing objects of a partial clone, never write a split index, and ignore
   `GIT_*` variables of the login environment. A session in a git folder whose baseline is not ready when its PTY
   would start waits at most 2 s, then starts (other folders start at once); a failed baseline leaves "Since session start" unavailable for that
   session with the note "No snapshot at session start". A snapshot folder above 1 GB stops "Since session start"
   for that session with "Snapshot too large". A restored or resumed session keeps the baseline of its record.
   Snapshot folders that no record, no open session and no running snapshot references are deleted.
8. **Same-folder warning** (design `Main.dc.html`): two live sessions whose folders resolve to the same working
   root (git toplevel of the folder, else the standardized folder) and that both had at least one write tool call
   (`Edit`, `Write`, `MultiEdit`, `NotebookEdit`, `Bash`; also when the permission was then refused) in the current
   process show a warning bar in both session views: "“<other name>” writes in the same working directory
   (<project>, <branch>, or "detached"). Changes can overwrite each other." with "Create own worktree" and a close button that
   hides it for that pair until one of them closes or moves. Three or more sessions: the bar names the other
   sessions (counted string). The sidebar row shows a warning mark while a conflict is shown. Sessions without
   signals never take part.
9. **Own worktree** ("Create own worktree" in the bar, session context menu "Move into own worktree"): enabled for
   a session in a git folder with a commit whose process is idle (`done`, `paused`, `error`, `limit` without a running
   turn) or ended, with no pending pause, and whose repo root is not the home folder or `/`; `waiting` disables it
   with the hint "Answer Claude Code first". A sheet shows the name (default: slug of the session name, editable,
   `[a-z0-9-]`), the target `<parent of the main worktree>/<repo>.worktrees/<name>` (the main worktree also for a
   session that already runs in a linked worktree) and branch `stellwerk/<name>` (both get `-2`, `-3`... when
   taken; a branch named `stellwerk` blocks the prefix and is reported), the notes "Uncommitted changes stay in
   <folder>." and "Ignored files (dependencies, .env) are not copied.", Create and Cancel. Create runs `git worktree
   add -b stellwerk/<name> <path> HEAD` in the repo off the main thread (timeout 10 min, the sheet shows progress and
   Cancel is disabled); the repo's own hooks and filters run as with a manual `git worktree add`. On failure the
   sheet shows git's message, names a branch or folder that exists afterwards (Stellwerk never removes them) and the
   session is untouched. On success the session moves: the state is checked again (a session that became busy
   meanwhile moves at the end of its turn; the header shows "Moving after this turn" with Cancel, which keeps the
   worktree and branch and says so; pause is disabled meanwhile), a running process ends (SIGTERM, as a relaunch) and the
   next launch resumes the Claude session in the new folder (same subfolder relative to the repo root when it
   exists there, else the worktree root), with a new changes baseline; a session without a resumable id starts
   fresh there (M4 Restart). Row, group, user name and layout position stay. Claude Code's trust dialog for the new
   folder is answered by the user in the terminal. Folder scans ignore folders whose name ends in `.worktrees`, so
   they never become folder groups. Stellwerk never removes a worktree or branch.
10. **Strings**: every new string in `en` and `de`; counted strings (restore banner, file count, other sessions in
    the warning) in `Localizable.stringsdict`.

## Out of scope

- "Let Claude commit" and "Reset file" in the changes view (agreed deviation; read-only view), staging or
  committing anything, removing worktrees or branches.
- Reading Claude Code transcripts (`transcript_path`); the last line comes from hooks.
- Changes of folders that are not git repositories; a diff of ignored files; per-session attribution of changes
  in a shared working tree.
- "Change mode" in the session context menu (not part of any milestone task).
- Resuming a history entry whose folder no longer exists in another folder.
- Persisting group membership and user names of open sessions in `workspace.json` (they go into session records
  only).
- Release readiness (M6: localization pass, accessibility, signed build, limit and notification re-checks), GUI
  automation (backlog).

## Acceptance criteria

- [x] T0 checks recorded in `docs/m0-spike.md` ("M5 T0" table, dated, Claude Code and git versions): `--resume` in a
      new sibling git worktree folder (trust dialog first or not, history shown, `cwd` and `session_id` in hooks)
      and a later `--resume` from the original folder; `--resume` after a SIGTERM during a turn; whether `claude`
      survives a SIGKILL of the process that owns its PTY (crash of the app); `--resume <id>` while that id still
      runs in another process (a survival in the previous check or a second process here stops wave 1 for a
      decision); the tool names of file writes in 2.1.337 (`Edit`, `Write`, `MultiEdit`,
      `NotebookEdit`); and the snapshot technique: tree of tracked and untracked files, works in a linked worktree
      and a `--shared` clone, no file created, deleted or changed in content in the project folder and its git
      directory (checksums of `index`, `HEAD`, refs, `packed-refs`; file lists of `objects/` and `lfs/`; no
      `*.lock`) also on a repo with an LFS filter and one with `core.splitIndex`, whether object freshening touches
      modification times, a filter in `info/attributes` (detected), a sha256 repo, time of a snapshot and of `worktree add` on this repo and on a repo with many tracked
      files, and the size of a snapshot folder.
- [x] `sessions.json` round trip, caps of 500 (history) and 50 (offer), broken file renamed, newer version
      read-only, missing file empty, second instance transient; saving at the latest 2 s after the first change
      under continuous changes; `workspace.json` stays version 2 and its M4 fixture round-trips unchanged (core and
      app tests).
- [x] Closing a session that had a prompt adds one history entry with outcome (an idle session after its answer
      is done with the answer line, a session closed mid-turn is stopped with its last tool, a limit session shows
      its last tool, an error shows its exit code or text), folder, working root, group, user name, Claude session id and baseline; a session without
      a prompt adds none; a session without signals is recorded as resumable (core and app tests).
- [x] Resume from history starts `claude --resume <id> --settings <file>` without `--session-id` in the recorded
      folder (stub `claude` argv), with the recorded group (or Ungrouped / Independent when it is gone) and user
      name, removes the entry and reveals the row; a resume that exits 1 before `SessionStart` offers Restart next;
      "Start new" for an entry without id launches `--session-id`; "Folder missing" offers no action; an id open in
      a row only reveals it; an id running outside Stellwerk (fake agents list) is not started; all disabled before the login environment is loaded (app tests).
- [x] Restore: the sessions of a run are offered at the next start, also after a simulated crash (no clean
      shutdown) and with the id after `/clear` and a prompt; Restore all reopens them in order with group, user name
      and independent flag through the same launch path, starts records without id fresh and moves records with a
      missing folder to the history; Select restores the chosen ones and moves the rest to the history; Discard
      moves all to the history; a record leaves the offer only when its session started (app tests with a
      file-backed archive in a temp folder).
- [x] History screen: day sections with an injected clock and Europe/Berlin (today, yesterday, weekday, date,
      across the DST switch), project and group filters including "No project", "No group" and "Independent", last
      line texts per outcome with and without a tool, Remove from history (core and app tests).
- [x] Snapshot and diff on a real git repo in a temp folder (core tests): modified, new untracked, deleted and
      renamed files, a binary file and a submodule appear with the right +/- counts since start and since the last
      commit; a file committed during the session shows since start but not since the last commit; ignored files
      never appear; a repo without commits works; the repo is unchanged after snapshot and diff (checksums of
      `index`, `HEAD`, refs; file list of `objects/`; no `*.lock`), also with an LFS-style clean filter configured
      (not run); a filter in `info/attributes` is refused; a stderr flood does not stall git;
      works in a linked worktree; a folder outside git gives "not a repository".
- [x] Unified diff and numstat parsers: hunks, added/deleted counts, new/deleted/renamed/binary files, a gitlink,
      paths with spaces, tabs and non-ASCII names, truncation after 3000 lines (core tests).
- [x] Changes view: header totals after a stub write turn, refresh debounced, only for sessions on screen, never
      two computations per session and at most two at once, switch between both bases, "No snapshot at session
      start", Cmd+D and the context menu open it, disabled outside git, error text on a git failure, Open in editor
      uses the plain text app (fake opener) (app tests with a fake git runner where git is not the subject).
- [x] Same-folder conflicts: two live sessions in the same repo (one in a subfolder) with write calls conflict;
      read-only sessions, ended sessions, sessions without signals and sessions in different worktrees of one repo
      do not; dismiss hides the pair until close or move; three sessions name both others (core and app tests).
- [x] Own worktree: path and branch naming with collision suffixes, the main worktree as root for a session in a
      linked worktree, slug rules, `stellwerk` branch conflict (core tests); Create runs `git worktree add` on a real
      temp repo, the session relaunches with `--resume <id>` in the worktree folder (same subfolder, or the root when
      the subfolder is missing), keeps token, group, user name and layout position, gets a new baseline; a session
      without a resumable id starts fresh there; a git failure leaves the session untouched and shows the message;
      disabled while running, waiting or pausing, outside git, on an unborn HEAD and for a repo at home or `/`; a
      session that became busy during `worktree add` moves after its turn, Cancel keeps the worktree; app tests
      never touch the user's real archive or snapshot folders; a
      `.worktrees` folder never becomes a folder group (core and app tests).
- [x] No keystroke is written to any PTY by Stellwerk (search of the final diff for `send(`, `process.send`,
      `insertText` and `write(` on `LocalProcess` or terminal views shows no new call); no write into a project
      folder except `git worktree add` (search of the final diff for file writes and git commands).
- [x] New strings in `en` and `de`, counted ones in the stringsdicts; `LocalizationTests` green.
- [x] `VERIFY_LEVEL=quick node .claude/verify.js` green on the plan branch.
- [x] Manual checks with the bundled app recorded in `docs/m0-spike.md` ("M5 manual checks"): close a real
      session and resume it from the history with its conversation; quit with three sessions (one in a group with
      a user name), restart, Restore all; Select and Discard; force-quit (crash) then restore; the changes view of
      a real session with edits since start and since the last commit, Open in editor; two real sessions writing
      in one repo show the warning; Create own worktree moves one with its conversation (trust dialog answered by
      the user).
- [x] docs/README.md (agreed deviations: read-only changes view, changes of the whole working tree; data flows,
      units, code routing), CLAUDE.md (system boundary includes the user's `git`, sessions.json and its lock, project writes only by `git worktree add` whose
      repo hooks run) and docs/ROADMAP.md updated (all four M5 tasks ticked).

## Post-merge checks

- Full `node .claude/verify.js` on `main` green (no CI: one full run when the session's work on `main` is done).

## Open questions

None.
