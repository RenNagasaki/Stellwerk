# Cumulative session token usage incl. subagents from Claude Code transcripts

Implementation plan: [2026-12-09-session-usage-subagents](../plans/2026-12-09-session-usage-subagents.md)

## Goal

The token figure in the session header and the sidebar shows the cumulative usage of the current conversation,
main conversation plus every subagent that ran or is running in it, so the developer sees what a session really
consumed. The cost figure stays as it is (it already includes subagents). The old figure (context size) moves
into a tooltip as context fill.

## Starting point

- `SessionSummary.tokens` = `StatusLineSnapshot.totalTokens` = `context_window.total_input_tokens +
  total_output_tokens`. Per the status line docs and the probes this is only the most recent main-context API
  response (cache included), not usage, and never contains subagents. Before the first answer it is `0`.
- `SessionSummary.cost` = `cost.total_cost_usd`. Probe 1 (2026-12-09, Claude Code 2.1.340, haiku, PTY): it
  includes subagents and internal helper agents; it equals the `cost-state` record's `modelUsage` written at exit
  (cache creation 65892 = main 32646 + subagent 32434 + about 800 from internal agents).
- Probe 2 (same day, same setup) settled the transcript behaviour:
  - `--resume <id>` keeps `transcript_path` (same file, old content kept) and `total_cost_usd` continues from the
    old value; `/clear` gives a new `transcript_path` and the cost restarts at 0.
  - A subagent transcript `<transcript path without .jsonl>/subagents/agent-<id>.jsonl` grows while the
    subagent runs, before `SubagentStop`; `.meta.json` lies next to it.
  - The main transcript holds no `isSidechain` entries; subagent turns live only in the subagent file.
  - `/compact` writes a `compact_boundary` system entry and a summary user entry, but no assistant entry with
    usage: compaction calls (like internal helper agents and title calls) appear in the cost only.
  - In this environment every Agent call ran with `requestShape: background`, also when `run_in_background:
    false` was asked; the file layout is the same either way.
- Assistant entries carry `message.id`, `message.model` and `message.usage` (`input_tokens`,
  `cache_creation_input_tokens`, `cache_read_input_tokens`, `output_tokens`); the same `message.id` appeared up
  to twice (identical usage in every case seen). JSON is compact (`"type":"assistant"`). The transcript format
  is not a documented interface.
- Developer decisions 2026-12-09: reading transcripts read-only is allowed; the figure is input + output +
  cache write + cache read; context fill only in the tooltip.

## Scope

- Core: parse `transcript_path` from the status line; an incremental transcript usage reader; a scanner that
  follows the main transcript and every `agent-*.jsonl` in its `subagents` folder and returns totals split
  main / subagents and by kind.
- App: a usage service that rescans a session on every status line refresh and on a timer while its process
  runs (subagents keep running while the status line is quiet), off the main actor; the summary's `tokens`
  becomes the conversation total; a tooltip with the split on the usage part of the Tabs header and of each
  side by side pane header; localized en/de.
- Semantics: tokens belong to the current conversation like the cost: `/clear` (new `transcript_path`) starts
  from zero, `--resume` continues with the whole transcript. A background subagent still running after `/clear`
  belongs to the old conversation and leaves the figure. No figure (cost still shown) from launch and after
  `/clear` until the first assistant entry with usage; this replaces today's `0`.
- Docs: system boundary and hard limits in `CLAUDE.md`, "How it works"/"Privacy" in `README.md`, probe results
  and the undocumented-format note in `docs/m0-spike.md`, routing and terms in `docs/README.md`, the header row
  in `docs/release-testplan.md`.

## Out of scope

- Own cost computation or a price table (status line cost already includes subagents).
- Tokens of calls the transcripts do not show (internal helper agents, title, compaction): documented as cost-only.
- A hint when macOS denies reading the transcript folder (the figure then stays absent); belongs to the
  backlog item "Full Disk Access hint".
- Usage in history records, per-group or per-project sums, charts.
- Nested subagents (a subagent starting one): counted only if their file lands in the same `subagents` folder; not probed.
- Storing anything from transcripts; reading anything but `type`, `message.id`, `message.usage`.
- New hook subscriptions (the status line already carries `transcript_path`).

## Acceptance criteria

- [x] `docs/m0-spike.md` has a section with probes 1 and 2 of 2026-12-09 (fields, file locations, resume, `/clear`, compaction, subagent file growing while running, cost includes subagents), and its intro names the transcript JSONL as the one undocumented source.
- [x] `StatusLineSnapshot` decodes `transcript_path` (fixture test with the recorded 2.1.340 shape; absent -> nil); `totalTokens` is removed with its test expectation.
- [x] The reader counts each `message.id` once per conversation (a repeated id replaces: test with a larger second value expects the second), sums the four kinds exactly, carries a partial line across reads (one line over three chunks; a UTF-8 character split at a chunk border), skips invalid lines, non-assistant entries and lines over the 64 MiB limit; a file whose assistant lines carry no usage reports no data, never 0.
- [x] The scanner reads only regular `.jsonl` files (a FIFO path returns no data without blocking), picks up a main file created after the first scan, adds subagent files that appear later, adds only the appended delta (exact totals), recounts a truncated or replaced file, resets on a new `transcriptPath`, keeps main totals when a subagent file is unreadable, and ignores `.meta.json`.
- [x] Header and sidebar show main + subagent totals; a running background subagent grows the figure on the next timer tick without a status line message; no scan runs for a session whose process ended, except the one final scan at exit (app tests with an injected sleep, no real Claude Code).
- [x] Lifecycle (app tests): `/clear` and any other `transcript_path` change restart from the new transcript; the figure survives process exit and a new launch until its first status line; the same path continues incrementally; Restart clears at once; closing a session forgets its state; triggers during a running scan coalesce into one follow-up scan; at most 2 sessions scan at once.
- [x] The usage part of the Tabs header and of each side by side pane header has a tooltip with main, subagents (count), the four kinds and the context fill (line omitted when the status line has none or 0 after `/compact`); the same text is the accessibility hint of that element; every new string in en and de, `LocalizationTests` green.
- [x] `CLAUDE.md` (system boundary, hard limits, pitfall line), `README.md` (How it works, Privacy), `docs/README.md` (routing, terms) and `docs/release-testplan.md` (header row) are updated; `wc -c CLAUDE.md` <= 25000.
- [x] `VERIFY_LEVEL=quick node .claude/verify.js` green for the final tree.

## Post-merge checks

- Manual: run the built app with a real session that starts a subagent; the header figure grows with the subagent and the tooltip shows it.

## Open questions

None. The questions the first draft left to T0 were answered by probe 2 before the OK (see Starting point).
