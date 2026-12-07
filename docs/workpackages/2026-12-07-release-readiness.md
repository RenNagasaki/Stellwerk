# M6: release readiness (localization, accessibility, README, signed and notarized build, re-checks)

Implementation plan: [2026-12-07-release-readiness](../plans/2026-12-07-release-readiness.md)

## Goal

Make Stellwerk ready for a first public release: every user-visible text in English and German with correct plurals,
usable with VoiceOver and the keyboard alone at WCAG AA contrast, a README that states what the app does, what it
never does (telemetry, tokens, writing the user's Claude Code configuration) and that it is not affiliated with
Anthropic, and a reproducible Developer ID signed, notarized and stapled ZIP. The two open behaviour questions from
M4 (usage limit signal, notification permission across an update) are re-checked under real conditions where they
occur, and recorded honestly.

## Starting point

- M0-M5 merged (last: aece56e). Full verify on `main` green.
- Localization: all app strings go through `L10n.string/format/plural` (`Sources/StellwerkApp/L10n.swift`), keys in
  `Support/{en,de}.lproj/Localizable.strings` (about 400 lines each) and `Localizable.stringsdict`;
  `Tests/StellwerkCoreTests/LocalizationTests.swift` keeps keys equal, used, non-empty and format specifiers aligned.
  Not covered yet: Info.plist strings (`UTTypeDescription` "Stellwerk session"), texts that reach the UI from
  `StellwerkCore` or from system APIs (errors, git messages), and count-dependent strings that may still use
  `L10n.format` instead of a plural. No terminology review of the German texts has been done.
- Accessibility: partial. About 30 `Image(systemName:)` uses, several rows with `onTapGesture` (sidebar, overview,
  split panes), some with `accessibilityElement/Action`, some icon buttons with labels. Colours are fixed in
  `Sources/StellwerkApp/Theme.swift` (dark design palette), never measured for contrast.
- Build: `tools/make-app.sh` builds `dist/Stellwerk.app`, ad hoc signed, no hardened runtime. Version 0.1.0 in
  `Support/Info.plist`. No root README.
- `docs/m0-spike.md`: "Notification permission after a rebuild with a changed binary: not run; re-check with the
  signed build (M6)". `StopFailure` with `rate_limit` is parsed (`HookEvent.swift`) but was never observed in a real run.
- The developer has a Developer ID Application identity in the login keychain and a `notarytool` keychain profile.
  Their names are passed as environment variables; the agent never reads, prints or stores credentials.

## Scope

1. Localization pass: inventory of every user-visible text path (SwiftUI, AppKit alerts, menus, panels,
   notifications, accessibility strings, texts that originate in `StellwerkCore` or system errors), all of them
   localized in en and de; `StellwerkCore` returns typed values only, the mapping to text lives in the app;
   count-dependent texts as stringsdict plurals; `InfoPlist.strings` for en and de; strings follow the app language,
   dates, times and numbers follow `Locale.current` (12/24 hour, decimal separator); the cost stays in USD (Claude
   Code reports USD) but is formatted by the locale; German terminology and style review (one term per concept,
   informal "du", typographic quotes and ellipsis consistent); a terminology table in `docs/README.md`.
2. Accessibility pass: every control has a localized VoiceOver label (icon-only buttons included), decorative images
   are hidden, status is never carried by colour alone, the terminal host is labelled with session name and status,
   every row or card that reacts to a click is reachable and operable by keyboard, there is a Cmd path to move focus
   out of and back into the terminal, sheets have default and cancel actions; Theme colour pairs meet WCAG AA with the
   classification fixed in the plan (T4); Reduce Motion: the app has no custom animations today, and a test keeps
   every future one behind a reduce-motion check.
3. Root `README.md`: what Stellwerk is, requirements, install from the notarized release ZIP (move to Applications
   before the first start), build from source, how it observes Claude Code, privacy statement (no telemetry, no
   network requests of its own, never reads/stores/sends login tokens, never writes the Claude Code configuration,
   which files it keeps locally), "not affiliated with Anthropic" notice, license AGPL-3.0 with the public source URL.
4. Developer ID build and notarized release ZIP: `tools/make-app.sh` signs with a Developer ID identity, hardened
   runtime and secure timestamp when `STELLWERK_SIGN_IDENTITY` is set (ad hoc stays the default); every bundle carries
   `LICENSE.md` and a generated `THIRD_PARTY_NOTICES.md` (licenses of every package linked into `Stellwerk` and
   `stellwerk-bridge`, headed by the source URL); `tools/release.sh` builds, verifies both signatures (runtime flag,
   timestamp, no `get-task-allow`), zips with `LICENSE.md` and the notices next to the app, records commit and version,
   and only with `--notarize` submits with `notarytool --keychain-profile "$STELLWERK_NOTARY_PROFILE" --wait`,
   staples, re-zips and checks with `spctl` and `stapler validate`. Each upload only after the developer's explicit
   OK in chat.
5. Manual checks with the developer, results in `docs/m0-spike.md` and in a new release test plan
   `docs/release-testplan.md`:
   a. the notarized ZIP as a user gets it: quarantine flag set, unpacked by Archive Utility, started once from the
      download folder (translocated) and once from Applications; hooks and status line work in both;
   b. notification permission across an update, from a clean state: dev bundle copies unregistered, the bundle id's
      entry removed from the notification settings (System Settings > Notifications, select, Delete; fallback: the
      entry removed from `com.apple.ncprefs` after a backup), build N (`CFBundleVersion` 1) started, prompt seen and
      allowed, build N+1 (0.1.1, `CFBundleVersion` 2, relinked binary) installed over it: permission kept, no new
      prompt. If the entry cannot be removed or no prompt appears, 5b is "not checkable" with the reason;
   c. usage limit: when a limit is hit in a Stellwerk session, whether `StopFailure` with `error: rate_limit` arrives
      and the row shows the limit status with reset time.

## Out of scope

- GUI automation of manual checks (backlog), new features, new languages, Dynamic Type style font scaling,
  an increased-contrast colour variant, the terminal's ANSI colours (Claude Code's output), reading terminal content
  with VoiceOver beyond what SwiftTerm provides, DMG packaging, auto update, CI setup, setting up the public mirror
  (backlog item), publishing the release (upload, tag, push: the developer does that).

## Acceptance criteria

- [ ] Every user-visible string path found by the inventory (T1 report) is localized in en and de. A source-scan test
      fails on `Text("`, `Button("`, `Label("`, `.help("`, `Toggle("`, `Picker("`, `Menu("`, `messageText = "`,
      `informativeText = "`, `title: "` with a letter in the literal in `Sources/StellwerkApp` (allowlist: symbols and
      numbers only), and on `NSLocalizedString`/`String(localized:` in `Sources/StellwerkCore`; it passes.
- [ ] Count-dependent texts use stringsdict plurals; a test fails when an integer format specifier appears in
      `Localizable.strings` outside an explicit, commented allowlist of non-count values; no count is passed as `%@`.
- [ ] `InfoPlist.strings` exist for en and de, the bundle contains them (verify), and a test reads the exported type
      description: de "Stellwerk-Sitzung", en "Stellwerk session".
- [ ] `LocalizationFormatTests` give the exact expected strings for `de_DE` and `en_US` with a fixed date and time
      zone: history day header and time, limit reset time (en 12 hour, de 24 hour), token counts and cost (USD,
      locale decimal separator).
- [ ] German texts follow the terminology table in `docs/README.md` (developer read the German UI and confirmed).
- [ ] Every interactive element has a localized accessibility label or a visible text label; status indicators name
      the status; the terminal host reads "<session name>, terminal" with the status as value (developer's VoiceOver
      check of main window, sidebar, overview, side by side, settings, new project, history, changes, worktree sheet:
      no unlabeled element).
- [ ] Every action reachable by mouse is reachable by keyboard alone with Full Keyboard Access on, including leaving
      and re-entering a focused terminal through a Cmd shortcut (developer's keyboard check confirmed).
- [ ] `ContrastTests` compute the WCAG ratio of every classified Theme pair (alpha composited) and pass:
      text >= 4.5:1, meaningful non-text >= 3:1, black/white = 21.0.
- [ ] A source-scan test fails on `withAnimation(`, `.animation(` or `.transition(` in `Sources/StellwerkApp` that does
      not go through the reduce-motion helper; it passes.
- [ ] `README.md` exists with the sections of scope item 3 including the public source URL, contains no personal
      data (privacy gate passes on commit); a grep of `Sources/` for `URLSession`, `URLRequest`, `NWConnection`,
      `CFNetwork` finds nothing.
- [ ] `tools/make-app.sh` without `STELLWERK_SIGN_IDENTITY` still produces the ad hoc bundle (verify green) with
      `LICENSE.md` and `THIRD_PARTY_NOTICES.md` in `Contents/Resources`; `tools/release.sh --dry-run` prints the full
      command list without signing or uploading.
- [ ] `tools/release.sh --notarize` ran with the developer's OK on a tree with the real source URL (not a
      `--test-build`): both executables show the runtime flag and a
      timestamp and no `get-task-allow`, notarization `Accepted`, ticket stapled, `spctl -a -t exec -vv` says
      `source=Notarized Developer ID`, `stapler validate` passes; commit, tree hash and version recorded.
- [ ] Manual check 5a (quarantined ZIP, translocated and from Applications, hooks and status line work) done and
      recorded in `docs/m0-spike.md`.
- [ ] Manual check 5b recorded in `docs/m0-spike.md`: observed result, or "not checkable" with the reason.
- [ ] Manual check 5c recorded in `docs/m0-spike.md`: observed result, or "not checkable" with the reason when no
      limit was hit before the merge.
- [ ] `docs/release-testplan.md` lists the manual checks a release candidate must pass (M1-M6, including 5a and 5b)
      with their status from this run; `CLAUDE.md` has a `release-check: testplan=docs/release-testplan.md` line.
- [ ] Roadmap: localization, accessibility, README and signed and notarized build ticked; each re-check item ticked
      only with a real observed result.
- [ ] `CLAUDE.md`, `docs/README.md` updated; `VERIFY_LEVEL=quick node .claude/verify.js` green on the final tree.

## Post-merge checks

- One full `node .claude/verify.js` on `main` (no CI) is green.
- `tools/make-app.sh` on `main` without signing variables still builds the ad hoc bundle.
- `git diff --stat <recorded tree hash> HEAD^{tree}` of the merge commit shows only docs changed since the notarized
  build (the squash merge drops the plan-branch commit; the tree hash stays findable).

## Open questions

- Public source URL for README and `THIRD_PARTY_NOTICES.md`: comes from the public mirror (backlog item, separate
  topic). Until the developer gives the URL, the README source line and the acceptance criterion on README stay open
  and block the merge. The manual checks 5a-5b may run before it with `tools/release.sh --test-build` (placeholder
  allowed, ZIP named `-test`, never published); the release run of the notarized-build criterion needs the URL.

Decided with the developer on 2026-12-07: existing Developer ID identity and notarytool keychain profile passed by
name, ZIP packaging, WCAG AA with minimal colour changes, re-checks may end as "not checkable" (roadmap item then
stays open), AGPL source offer through a public mirror URL, notification check in the developer's account after
removing the bundle id's notification entry (`tccutil` does not cover notifications).
