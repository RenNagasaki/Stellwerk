# Pulse the frame of a waiting session

Implementation plan: [2026-12-11-waiting-pulse](../plans/2026-12-11-waiting-pulse.md)

## Goal

A session that waits for an answer (permission, question, elicitation) draws attention in the main window: its
tab and, in side by side, its pane frame pulse in the waiting colour until the developer answers it or selects it.
Today a waiting session only changes its status dot and label, which is easy to miss when many sessions run.

## Starting point

- `SessionSummary.status` is `.waiting(reason)` while a session waits; `waitingSince` marks the start of the wait.
- The selected session is `AppModel.selectedToken`; in side by side the selected pane has an accent frame
  (`SplitPanes.swift`), in tabs the selected tab has an accent bottom line (`TabsView.swift`, `TabItem`).
- Settings live in `AppSettings` (`workspace.json`, lenient decoding), edited in `SettingsSheet` as a draft and saved
  through `AppModel.saveSettings`.
- Animations go only through `Motion` (`AccessibilityTests` scan for others); colours come from `Theme.Hex` and
  `ContrastTests` hold every pair; the terminal background is tinted by `AppModel.terminalBackground`.

## Scope

- Setting `waitingPulse` in `AppSettings` (saved in `workspace.json`, lenient to defaults):
  - `mode`: `off` | `once` | `repeating` (default `repeating`),
  - `interval`: 5 | 10 | 30 seconds (default 10), used by `repeating`,
  - `afterSelection`: `acknowledge` (default; selecting a waiting session ends its pulsing until its next wait) |
    `pulseAgain` (pulsing resumes with a new burst when the still waiting session is deselected).
- A burst is 3 pulses of the frame in `Theme.waiting` (about 2 s in all). `once` = one burst when the wait starts
  (or, with `pulseAgain`, when the session is deselected); `repeating` = such a burst every `interval` seconds from
  that anchor.
- Pulsing applies to the tab (Tabs arrangement) and the pane frame (Side by side). The selected session never
  pulses. Pulsing ends when the session stops waiting (answered, interrupted, ended, relaunched) or is selected.
- "Selected" means `AppModel.selectedToken == token`, also when no tab or pane shows it (Overview, History, side by
  side with the session outside the columns). A selected history row hides the session selection (`selectedToken`
  is nil) and counts as a deselection; leaving the history row brings the session back as selected. A wait that starts while the session is selected counts as seen (`acknowledge`: no pulsing for this
  wait; `pulseAgain`: the first burst comes at the deselection).
- A wait is one `waitingSince` episode; a change of wait reason within it does not restart it. Subagent waits
  (status `.waiting` from a subagent) pulse like any other wait.
- A settings save applies at once: `off` ends all pulsing; a new mode or interval reschedules from the episode's
  anchor; the selection memory of the running wait is kept.
- Bursts in a tab bar that does not show the session (other group) run unseen; accepted (developer decision), the
  sidebar status and notifications cover it.
- Reduce Motion: instead of bursts a static frame in `Theme.waiting` is shown from the anchor until the session is
  answered or selected (both `once` and `repeating`); `off` shows nothing.
- Burst timing as pure Core logic (`WaitingPulse`), time injected; the app drives it with an injectable sleep.
- Settings UI: picker for the mode, picker for the interval (disabled unless `repeating`), picker for the behaviour
  after a selection (disabled when `off`); strings in en and de.
- Contrast: `Theme.waiting` as a frame reaches 3:1 on the tab bar background and on every tinted terminal background
  up to `TerminalTint.safeStrength` (ContrastTests; like every tinted pair, above it Settings already warns).
- Release test plan rows for the manual checks.

## Out of scope

- Sidebar rows and overview cards (developer decision: tab and pane only).
- A configurable pulse count, sounds or notifications (notifications stay as they are).
- The Stop button bug (parked), other backlog items, a release.

## Acceptance criteria

- [x] `AppSettings.waitingPulse` round-trips through `workspace.json`; a missing or invalid value decodes to the defaults (`repeating`, 10 s, `acknowledge`), proven by Core tests.
- [x] Core tests prove the burst schedule: first burst at the wait start, `repeating` every interval after it, `once` only one burst, no burst while selected or not waiting, `acknowledge` stops for the rest of the wait, `pulseAgain` starts a new burst at deselection; a new wait (new `waitingSince`) starts over.
- [x] App tests with an injected clock and sleep prove: a waiting unselected session gets bursts; selecting it or answering it (status leaves waiting) stops them; a relaunch resets it; `off` gives none; the static frame state holds from the anchor until answered or selected; a first check a few milliseconds after the wait start still runs the first burst; one burst is exactly 3 on/off phases ending off; selecting a history row and leaving it again is a deselection and a reselection.
- [x] All pulse and frame animations go through `Motion`; the `AccessibilityTests` scan also catches `phaseAnimator`, `keyframeAnimator`, `repeatForever`, `withTransaction`, `.transaction(` and `TimelineView(.animation` and stays green without new exceptions.
- [x] `ContrastTests` hold `Theme.waiting` as a frame at 3:1 on the tab bar background and on tinted terminal backgrounds for every palette colour at `TerminalTint.safeStrength`.
- [x] Settings sheet shows the three controls with en and de strings; the localization test stays green.
- [x] Release test plan has rows for: bursts on tab and pane, stop on select and on answer, both after-selection behaviours, Reduce Motion static frame, the interval choices.
- [x] CLAUDE.md and docs/README.md mention the setting and its Core type; the roadmap task is ticked.
- [x] Green `VERIFY_LEVEL=quick node .claude/verify.js` for the final tree.

## Post-merge checks

- No CI build job exists; per the no-CI rule one full `node .claude/verify.js` on `main` when the session's work there is done.

## Open questions

None.
