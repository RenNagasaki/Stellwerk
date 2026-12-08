# Keep conversations ended by /clear in the history

Implementation plan: [2026-12-08-clear-history](../plans/2026-12-08-clear-history.md)

## Goal

A conversation ended by `/clear` inside a running session is kept in the history like an ended session, so it can
be resumed with `claude --resume <old id>`. The row keeps running with the new Claude session id. Today the
pre-clear conversation is lost from Stellwerk's view: the row's record follows the new id and nothing points to the
old one. Developer decision 2026-12-08: record the pre-clear conversation on `SessionEnd` `reason=clear`; a
"start fresh" button is a later, separate item.

## Starting point

- `docs/m0-spike.md`: `/clear` = `SessionEnd` `reason=clear` with the old `session_id`, then `SessionStart`
  `source=clear` with a new id, same process. `--resume <old id>` shows only the cleared conversation; a resumed
  launch keeps its id in hooks (so a resumed conversation's `SessionEnd` carries the resumed id).
- Terminal title after `/clear` (m0-spike "Title after `/clear`"): back to generic `Claude Code`, the next prompt sets
  a new title. `SessionController` ignores generic titles and keeps `claudeTitle`, so the display name at the
  `SessionEnd` is normally the cleared conversation's title. Open: whether hook delivery can lag behind a new
  prompt's title, and what an in-TUI `/resume` emits.
- `SessionStatusTracker` adopts the new id on `SessionStart` and tracks `promptedSessionIDs`; `SessionEnd` only sets
  `endReason`; `lastAnswer` lives until the next `Stop` (also across `/clear`). Recorded fixtures
  `recordedSessionEndClear` / `recordedSessionStartClear` exist (`Tests/StellwerkCoreTests/HookEventTests.swift`).
- `SessionController.record(...)` builds the row's `SessionRecord` (id = session token, `startedAt` =
  `launchStartedAt`); `AppModel` keeps `currentRun` in step and calls `SessionArchive.close` when a row closes.

## Scope

Terms: the conversation a `/clear` ended is the "cleared conversation" (type `ClearedConversation`); its history
entry is the "clear record".

- Probe with a real `claude` (T1): hook arrival vs. title of the next prompt, and in-TUI `/resume <old id>` after
  `/clear` (hooks, ids, reasons); result in `docs/m0-spike.md`.
- Tracker: the conversations of a launch (start time, start stamp, last answer of that conversation) and the cleared
  conversation a `SessionEnd` `reason=clear` ended, robust against the `SessionEnd` arriving after the `SessionStart`.
- Controller and app: when the cleared conversation had a prompt (in any launch of the row, or as the resumed id),
  write a clear record: new record id, `resumeSessionID` = the cleared id, `outcome` done, `startedAt` = conversation
  start, `endedAt` = end of that conversation, `lastActivity` = the last answer of that conversation (nil when it
  had no `Stop`, also for a resumed conversation without a new answer), name/group/user name/folder/working
  root/baseline as the row's record at that moment. The history screen shows it like any ended session (no new UI).
- The row's own record: `startedAt` becomes the start of the current conversation (launch start, or the last clear).
  The header "since" keeps the row start (`SessionController.startedAt`), unchanged.
- Behaviour change: ids written as clear records count as archived for the row. A row whose prompted ids are all
  archived (e.g. `/clear` with no prompt since, also after a pause, resume, move or restart) gives no record: not in
  the current run, not offered for restore, no history entry on close.
- In-TUI `/resume` back to an archived id: handled per the T1 result (see plan T3); no duplicate history entries
  for one id from one row.

## Out of scope

- The explicit "start fresh" button.
- A distinct outcome or label for clear records (no `SessionRecord` schema change, no new UI strings).
- `/clear` in sessions without signals (no hooks; nothing to detect; row records unchanged).
- History order for a clear record that arrives late: `close` inserts it first even if a row closed in between
  ended later (sub-second window, accepted).
- Duplicate history entries across two rows that run the same Claude id (History Resume in one row, in-TUI
  `/resume` in another): each row records its own close; accepted.
- The history cap (500) stays; frequent `/clear` fills it faster.
- M6 release work, the design view plan.

## Acceptance criteria

- [x] `docs/m0-spike.md` records the T1 probe: hook arrival around `/clear` relative to the next prompt's title, and
  what an in-TUI `/resume <old id>` after `/clear` emits, with evidence.
- [x] After a prompt and `/clear` in a running session, the history gains exactly one clear record with
  `resumeSessionID` = the old id, outcome done, `startedAt` = start of that conversation, `endedAt` = its end, the
  last answer of that conversation as activity and the row's display name at that time (a title set after the next
  prompt does not change it); the row keeps running and its record follows the new id.
- [x] History Resume of that record starts `claude --resume <old id>` in a new row while the original row keeps running.
- [x] `/clear` before any prompt in a fresh launch writes no clear record.
- [x] A conversation resumed from history (or restored) and then cleared without a new prompt is recorded (the
  resumed id counts as prompted), with no last answer.
- [x] Two clears in one launch give two records with non-overlapping times; the second conversation without its own
  `Stop` has no last answer (not the first one's); also when the `SessionEnd`s arrive after the `SessionStart`s.
- [x] After `/clear` and a prompt, the row's record has `startedAt` = time of the clear; the row's `startedAt`
  (header "since") is unchanged.
- [x] A row whose prompted ids are all archived has no current-run record, also after a relaunch (pause or Restart),
  and closing it adds no history entry; `RestoreTests.restoreAfterCrash` reflects this with the real hook order.
- [x] In-TUI `/resume` back to a cleared id gives no second history entry for that id (behaviour per T1).
- [x] Without signals nothing changes: no clear record, row record as before.
- [x] Tracker unit tests use the recorded `SessionEnd`/`SessionStart` clear fixtures.
- [x] `CLAUDE.md`, `docs/README.md` and `docs/release-testplan.md` describe the clear record, the archived-id rule and
  the new `startedAt` meaning; roadmap task ticked.
- [x] `VERIFY_LEVEL=quick node .claude/verify.js` green for the final tree.

## Post-merge checks

- None beyond the repo verify step plan-cli prints.

## Open questions

None.
