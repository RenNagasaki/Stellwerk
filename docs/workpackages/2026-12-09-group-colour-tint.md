# Terminal background tinted by group colour, free group colour

Implementation plan: [2026-12-09-group-colour-tint](../plans/2026-12-09-group-colour-tint.md)

## Goal

Make a session's group recognisable inside its terminal: the terminal background takes a subtle tint of the
group colour, with the strength set by a slider in Settings. Group colours become freely choosable through the
macOS colour panel, with the six palette colours kept as quick picks. Developer decisions 2026-12-09.

## Starting point

- `GroupColor` (`Sources/StellwerkCore/Workspace/SessionGroup.swift`) is a six case enum (blue, amber, green, red,
  violet, grey) with fixed `rgb`, stored in `workspace.json` (version 2) as its raw value, decoded leniently with
  default blue. `nextUnused` gives new and folder groups the least used palette colour.
- The group context menu (`ContextMenus.swift`, also shown in the menu bar Group menu) has a Colour picker over
  the six cases; `AppModel.setColor` writes through `WorkspaceModel` (saves 0.5 s after the last change).
- Every terminal uses the fixed `Theme.backgroundNS` (`SessionTerminalView.init`, `TerminalViews.swift`).
  SwiftTerm's `nativeBackgroundColor` can be set at runtime. `TerminalHost` is placed from `TabsView` and
  `SplitPanes`.
- `ContrastTests` measures Theme pairs with its own WCAG luminance/ratio code; group colour dots are listed as
  decorative (not measured).
- Settings sheet edits a draft of `AppSettings` and applies it on save.

## Scope

- T0 probe: record which foreground colours Claude Code's TUI draws (default dark theme) and whether it reacts
  to a changed terminal background (OSC 11), in `docs/m0-spike.md`.
- Core: palette plus custom group colour model with a backward compatible string encoding (`GroupColor` stays
  `RawRepresentable` with a String raw value); shared WCAG contrast math (luminance, ratio, mix, lightening to a
  target ratio); terminal tint computation with a fixed maximum strength; `AppSettings.terminalTint` (default
  0.06, clamped to 0...max).
- App: display colour of a group (custom colours lightened until 3:1 on every sidebar/main surface; palette
  colours unchanged); terminal background per session from its bucket, applied to the terminal view and to the
  padding around it and the selected tab (one surface); "Custom Colour...(U+2026)" entry in the group context menu (and so
  in the menu bar Group menu) opening the shared `NSColorPanel` bound to that group, changes applied live; slider
  in a new Settings section "Appearance"; en and de strings.
- Tests (Core and App), `ContrastTests` moved onto the Core contrast math and extended with Claude Code's probed
  colours, release test plan entry, docs.
- No `workspace.json` version bump: an older build reads a custom colour as blue and drops `terminalTint` on its
  next save. Accepted because 0.1.0 is not released yet (only developer builds are affected).
- Naming: type and file names use the existing `Color` spelling (`PaletteColor`, `GroupColorPanel`, folder
  `Sources/StellwerkCore/Color/`); localization keys keep `colour`.

## Out of scope

- Per-session colours, coloured frames or header strips.
- Changing Claude Code's theme or any Claude Code configuration (hard limit: never write the user's config).
- Tinting anything other than the terminal background (cursor, selection, foreground stay as today).
- A light app theme.

## Acceptance criteria

- [x] `docs/m0-spike.md` has a section "Terminal tint probe (2026-12-09)" with the foreground and background
  colours Claude Code drew in a real run (code, RGB, role, where), the active theme, and whether its output changed
  with the OSC 11 answer.
- [x] An existing `workspace.json` whose groups use palette names loads with the same colours; a custom colour is
  stored as `"#RRGGBB"` and round trips; `"#7db3ff"` decodes as `.palette(.blue)`; an invalid or unknown value
  decodes as blue (Core tests).
- [x] Picking a palette colour or a custom colour (colour panel) from the group context menu or the menu bar Group
  menu changes the group colour; any colour equal to a palette value is stored as that palette entry (decode,
  `setColor` and the panel all normalize); a click anywhere in a Stellwerk window closes the colour panel and
  stops it sending (developer decision 2026-12-09); when the colour is custom the picker shows a selected "Custom" row
  (App tests on the model, `colourChoices(current:)` and the menu items); panel drags apply at most once per run
  loop turn.
- [x] `nextUnused` still hands out palette colours, ignoring custom ones (Core test).
- [x] A session in a group gets the base background mixed with the group's display colour at the settings strength
  (blue at 6 % = `0x161B23`); sessions in the Ungrouped or Independent bucket and strength 0 get exactly
  `0x0F1115`; the value follows a group colour change, a move to another group and a saved slider change without
  relaunch; `TerminalHost` applies it to the terminal view (App tests with concrete hex values). The padding around
  the terminal and the selected tab use the same value (manual check, see the release test plan criterion).
- [x] Settings has a slider 0 to 50 % in 1 % steps (developer decision 2026-12-09), default 6 %; above the safe
  strength 11 % (the value ContrastTests prove) it shows a readability warning; stored in `workspace.json`,
  out-of-range or NaN values clamped on load and on save (tests for both); the value text and VoiceOver value read "6%" (en_US) and
  "6\u{00A0}%" (de_DE) at 0.06.
- [x] `ContrastTests`: `text` and `secondaryText` keep 4.5:1 on the tinted background at the safe strength for every
  palette colour and for the extremes white, black, red, green, blue, cyan, magenta, yellow (after lightening);
  the selected tab's status colours and accent underline keep 3:1 on it; the probed Claude Code colours keep their
  role threshold at the safe strength (text 4.5:1, dim text at 50 % opacity and borders 3:1), each only where it
  reaches that threshold on `0x0F1115`; every group display colour keeps 3:1 on background, sidebar, surface, selectedRow and
  hover; palette colours are unchanged by lightening; the doc comment lists group colour dots as measured.
- [x] `ContrastTests` uses the Core contrast math; no second copy of luminance/ratio remains.
- [x] New strings exist in `Support/en.lproj` and `Support/de.lproj`; the settings window title fits the new
  section; the localization test is green.
- [x] Release test plan has a manual check "terminal tint keeps Claude Code's own TUI readable, the pane header
  distinct, and padding and selected tab tinted like the terminal"; it was run once with the developer on a verify bundle and the result recorded.
- [x] Green `VERIFY_LEVEL=quick node .claude/verify.js` on the final tree; roadmap task ticked.

## Post-merge checks

- `main` contains one squash commit for the plan with both documents archived; quick verify stamp matches.

## Open questions

None.
