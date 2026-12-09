# Sidebar: Ended status, history rows in groups, row name after /clear

Implementation plan: [2026-12-09-sidebar-ended-history](../plans/2026-12-09-sidebar-ended-history.md)

## Goal

Make the sidebar tell the user what happened to a session: after `/clear` the row shows the new
conversation, a session whose Claude Code process has ended reads "Ended" instead of "Done", and ended sessions
(the history) appear as "Ended" rows inside their group, Ungrouped, Independent or project section, controlled by
a setting that is on by default.

## Starting point

- After `/clear` Claude Code sets the terminal title to the generic `Claude Code` (docs/m0-spike.md, title table).
  `TerminalTitle.parse` returns nil for it and `SessionController.titleChanged` keeps the old `claudeTitle`, so the
  row keeps the cleared conversation's name until the next prompt brings a new title. The cleared conversation
  itself goes only to the history screen.
- `SessionStatusTracker` sets `.done` both when a turn ends (process alive) and when the process ends normally,
  by a requested stop or for a relaunch. `StatusCategory` and `StatusPresentation` know only "Done".
- History records (`SessionRecord` in `sessions.json`: closed sessions and conversations ended by `/clear`) are shown
  only on the history screen. `SidebarSections.make` builds sections from open sessions only.
- `AppSettings` (in `workspace.json`, version 2) decodes every field leniently with defaults.

## Scope

1. Row name after `/clear`: at `SessionEnd` `reason=clear`, after the clear record took the old name, the
   session's Claude title is dropped, so the row shows the folder name until the new conversation's title arrives.
   A user-given name stays.
2. New status `SessionStatus.ended` and `StatusCategory.ended` (sorted last), set by the tracker when the process
   ends normally (exit 0), by a requested stop and for a relaunch. Everywhere outside presentation and the status
   sort it behaves like `.done` did before (notifications, activity probe, record outcome, availability).
   Own label ("Ended" / "Beendet"), short label, count string, colour and dot style distinct from Done and Paused.
3. History rows in the sidebar: setting `sidebarHistory` in `AppSettings` (show: Bool, default true; period: today,
   7 days, 30 days, all, default 7 days), edited in the settings sheet. Records whose `endedAt` lies in the period
   appear as "Ended" rows below the open sessions of their section, newest first: groups sort by the record's group
   when it still exists, else Independent for independent records, else Ungrouped; projects sort by folder
   (Independent section for independent records); status sort in the Ended section. Search covers them (name,
   project label, group name). Sections that hold only history rows are shown. A record whose
   `resumeSessionID` is the current Claude session id of an open row is not shown (that conversation is open).
   Project labels come from one map over open and history folders (paths through `ProjectPath.standardize`).
4. A click on a history row selects it; the main area shows a detail card (name, project, group, started and ended
   time, outcome, last activity) with Resume and Start new. Action rules (one shared function over the existing
   `historyAction` / `historyBlock`): blocked (folder missing, running elsewhere) -> block text, both disabled;
   otherwise Start new is enabled while `canStartSession`; Resume is enabled while `canStartSession` and the record
   has a `resumeSessionID` (an id already open in a row reveals that row, as `resumeFromHistory` does). Double click
   runs `historyAction` (resume, else start new, nothing when blocked). Context menu: Resume, Start new, Remove from
   history with the same rules; the same three as menu bar commands for the selected history row. While a history
   row is selected, menu commands that target the selected session (session menu items, View Changes, design and
   group items that act on the selected session's group; a focused group header keeps its own actions) are disabled. The history selection ends on every path that selects or starts a session (one
   setter for `selectedToken`), on a Resume / Start new that starts or reveals a session, on Remove, and when the record is no longer among the
   sidebar's history rows (show off, period, search, removed, cap). Keyboard: history rows take the sidebar focus
   (Return/Space selects); Cmd+L falls back to the first history row when no open row exists; the no-match hint
   counts history rows. A Resume or Start new that starts nothing (running elsewhere, start refused) keeps the
   selection, so the block text stays visible. The section header number, tooltip and VoiceOver value use the same row count.
   `historyBlock` (file system check) runs only for the selected row, the context menu and the double click, not per
   rendered row. The period filter is re-evaluated at least once a minute (an observable minute tick in `AppModel`, driven by an
   injected sleep like `ActivityProbeService`) and on every model change.
5. en and de strings, accessibility labels, tests, docs.

## Out of scope

- History rows in the overview, tabs, side by side, rails, the waiting list or the Dock badge.
- Dragging, renaming or regrouping history rows.
- Changes to the history screen, `sessions.json` format or the history cap (500).
- Keeping conversations left by an in-terminal `/resume` (Backlog item).
- Restore-offer records (`restoreOffer`): they stay on the history screen's banner only.
- A launch that never started keeps the tracker's initial `.done` (unchanged).
- The header's open count ("N open") and keyboard next/previous session: they stay over open sessions only.

## Acceptance criteria

- [x] App test: after `SessionEnd` `clear` and `SessionStart` `clear` (generic title in between) the row's name is the folder name, the new clear record's name is the old title, and a later task title becomes the row's name; a user name survives the clear.
- [x] Core test: process exit 0, a requested stop and a relaunch leave the tracker in `.ended`; a `Stop` hook with a live process gives `.done`; pause gives `.paused`; exit 1 gives `.error`.
- [x] Tests prove `.ended` behaves like the old `.done` outside presentation: no notification on process end, activity schedule unchanged for ended sessions, record outcome `.done` / `.stopped` as before.
- [x] Rows and tooltips read "Ended"/"Beendet" for an ended session and "Done"/"Fertig" for an idle live one; (test over `StatusPresentation`); the dot style and colour differ from Done and Paused; the new colour is in `ContrastTests.statusColours` and meets 4.5:1 on every surface there.
- [x] Core tests for the sidebar history: period filter at its limits (today, 7, 30 days, all; ended exactly at the boundary, one second before; a window across a DST change), show off gives no history rows, a record open in a row is hidden, placement in groups sort (existing group, vanished group, independent, ungrouped), projects sort, status sort, search match, order newest first, sections with only history rows.
- [x] `AppSettings` decodes a file without `sidebarHistory` to show on, 7 days; an unknown period falls back to 7 days; encode and decode round-trip.
- [x] App test: saving settings with history off or another period changes `AppModel.sections` at once; manual check (developer, built app, before the merge): the settings sheet shows the switch and the period picker, disabled when off.
- [x] App tests: selecting a history row sets the history selection and no session counts as selected; Resume and Start new start the session, take the record out of the history and select the new row; a resume blocked as running elsewhere starts nothing and keeps the record; starting a new session from the plus menu, closing a session and selecting a session end the history selection; Remove, show off and a period that excludes the record end it; header open count unchanged by history rows; action rules covered (blocked, no resumable id, cannot start).
- [x] Every new UI string is in `Support/en.lproj` and `Support/de.lproj` (counts in `Localizable.stringsdict`); the localization test is green.
- [x] History rows, the detail card and new menu items have accessibility labels (`AccessibilityText` tests for row and section values); every context menu action has a menu bar path; menu commands for the selected session are disabled while a history row is selected (model test over the enable flags).
- [x] docs/README.md, CLAUDE.md and docs/release-testplan.md updated; roadmap task ticked.
- [x] Green `VERIFY_LEVEL=quick node .claude/verify.js` for the final tree.

## Post-merge checks

- One full `node .claude/verify.js` run on `main` in the main checkout (repo has no qualified CI), when the session's work there is done.

## Open questions

None.
