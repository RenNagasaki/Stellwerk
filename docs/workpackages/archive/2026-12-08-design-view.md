# Design view: embedded Claude Design artifact per project

Implementation plan: [2026-12-08-design-view](../plans/2026-12-08-design-view.md)

## Goal

A project can carry a link to its Claude Design artifact in `.claude/design.json` (field `url` =
`https://claude.ai/artifact/<id>`). Stellwerk shows that artifact in an embedded web view (WKWebView) in its own
window per project, so the developer compares app and design next to the sessions working on it. When no link
exists, the developer enters it in that window and Stellwerk writes `.claude/design.json` with only the URL.
The hard limits, the system boundary and the README privacy statement are amended precisely for this one
exception to "never calls Anthropic endpoints" and "project folders are written only by `git worktree add`".

## Starting point

- M0-M6 done; M7 open. Stellwerk makes no network requests itself and writes project folders only through
  `git worktree add` (CLAUDE.md hard limits and "Important for working in the repo", README > Privacy).
- `GitLocator` (`Sources/StellwerkCore/Changes/GitLocator.swift`) already resolves `repoRoot` (main worktree)
  and `commonDir` for a folder; every git call goes through `Changes/`.
- The session header shows the Changes button (`ChangesViews.swift`, `TabsView.swift` > `SessionHeader`); menu
  bar commands live in `StellwerkApp.swift`; the main window is AppKit-managed by `AppDelegate`.
- Developer decisions 2026-12-08 (session file `2026-12-08_plan-roadmap-task-design-view.md`): own window per
  project; dedicated persistent `WKWebsiteDataStore` with a settings action to remove its data; `design.json`
  carries only `url` (the developer's own design-cli tooling is not a Stellwerk concern); written in the main
  checkout plus an exclude line in the repo's `info/exclude`; an existing file is never overwritten.
- Unknown: whether claude.ai sign-in (Google, email code, SSO) works inside a WKWebView. T1 verifies it first.

## Scope

- Spike (T1): real claude.ai artifact in a WKWebView with a dedicated persistent data store: public artifact
  without sign-in, private artifact with sign-in by email code, Google and (if available) SSO; every host the page
  loads from (Web Inspector network tab: main frame, subframes, subresources); subframe schemes the artifact
  renderer uses; where WebKit keeps the store on disk; sign-in kept after a restart; data removal. Recorded in
  `docs/m0-spike.md` by host class only (no artifact or org ids, no e-mail, no SSO tenant host).
- Core (`Sources/StellwerkCore/Design/`): reading `.claude/design.json` (none, linked URL, invalid with reason),
  Stellwerk's own URL contract `^https://claude\.ai/artifact/[A-Za-z0-9_-]+/?(?:[?#].*)?$`, the link folder as a
  pure function of the session's existing `GitLocateResult` (main checkout; the folder itself only outside git;
  no link folder when git refused or is unusable inside a repo), the create-only writer (`{"url": ...}` as a JSON
  string literal; one exclude line `.claude/design.json*` appended to `<commonDir>/info/exclude`), the web view
  navigation policy as a pure function.
- Setting "Open designs as tabs" (default off, developer decision 2026-12-09): off = own design windows; on = each
  design opens as a macOS window tab in the main window's tab group (the main window's tab is titled "Sessions",
  one tab per design, a tab can be dragged out into its own window). Applies to designs opened afterwards; open
  ones stay where they are. Stored in `AppSettings` (`workspace.json`, additive key, lenient decoding, default off).
- App: one design window per link folder (reopen focuses it, never restored, never keeps the app alive; closing
  the main window quits the app), web view with the dedicated store and no Safe Browsing lookups, toolbar Reload and
  Open in browser, empty state with link entry, invalid state with Show in Finder; "Design" button in the session
  header and the split pane header, "Show Design" (Cmd+Shift+D) in the Sessions menu; settings action "Remove design
  view sign-in data" (two-step, immediate, closes and releases all design web views first); en/de strings,
  accessibility, Theme colours.
- Docs: CLAUDE.md (system boundary, hard limits, write paths, window lifecycle, pitfalls), README (Privacy incl.
  store location, feature), docs/README.md (unit, data flow, term table), release test plan section, roadmap tick.

## Out of scope

- The other M7 tasks (`/clear` history, sidebar fixes, signed and notarized release run), mirror CI and `site/`.
- Editing, changing or removing an existing link from Stellwerk (the file is only created, never rewritten;
  the developer edits or deletes it in the file system). Any other field of `design.json` (slug, title, ui ...).
- Calling Anthropic APIs, reading cookies or web storage, injecting scripts, any native rendering of the design.
- Changes to `Support/Info.plist` (no camera, microphone or other usage strings: media capture is denied).
- Auto-loading at app start or in the background: the web view loads only when the developer opens the window.

## Acceptance criteria

- [x] `docs/m0-spike.md` > "Design view T1 (2026-12-08)" records per sign-in method (public, email code;
      Google, Apple, SSO as "not tested" with the reason) the result, the host classes the page loads from, the subframe schemes, the store
      location on disk, persistence after a restart and data removal, the build used for persistence (script probe
      or bundled probe), and the navigation rules derived. If no sign-in method works for a private artifact or the
      sign-in does not persist in any probe, work stopped after T1 and the developer gave a new OK.
- [x] Core tests (suites named `Design...`) cover the reader (missing, valid variants, wrong host, `http`,
      `claude.ai/design/...`, non-JSON, no `url`, extra fields ignored, directory or > 64 KiB = unreadable), the link
      folder (main checkout for a real linked worktree and a subfolder; separate git dir and bare repo + worktree use
      the toplevel; submodule = its toplevel with the exclude in its module dir; `notRepository` = folder;
      `refused`/`gitTooOld`/`gitUnavailable` with `.git` above = no link folder; symlinked path = same root), the
      writer (existing file or dangling symlink untouched, `.claude` as file or symlink refused, missing root not
      recreated, exact bytes `{"url": "https://claude.ai/artifact/abc"}\n`, quote and backslash in the fragment
      round-trip, exclude line appended once incl. no-trailing-newline and commented-line cases, none outside git,
      invalid URL writes nothing, exclude failure writes no file) and every navigation rule from T1.
- [x] App tests: header, split pane header and menu call the presenter with the session's link folder; a main
      checkout session and a worktree session (real repo) give the same root; entry points disabled while a sheet is
      open, while locating and while removing; the real `DesignWindows` with a plain content factory keeps one window
      per root, `isRestorable == false`, `closeAll` empties it; removal runs `[closeAll, remove]` (fake presenter and
      fake remover share one log) and reports failure; Open in browser and Show in Finder go through `URLOpening`;
      invalid entry writes nothing and shows the error; the quit type (`DesignQuit.swift`, fakes for confirm and
      terminate) terminates after a confirmed main window close and closes the design windows first, and does nothing
      on a declined confirmation.
- [x] Setting "Open designs as tabs": Core test that a `workspace.json` without the key decodes to "windows" and the
      value round-trips; app tests with the real `DesignWindows` (plain content): with the setting on, a shown design
      is a tab of the main window's tab group (`tabbedWindows` contains both) and the main window's tab title is the
      localized "Sessions" and the design tab is the group's `selectedWindow`; a second `show` of the same root adds no
      window and selects it, also after `moveTabToNewWindow` (then it stays out of the main group); with it off, the
      design window has `tabbingMode == .disallowed` and is not in the group; switching the setting leaves an open
      design where it is; the fake presenter records the `opening` AppModel passes after Save (Cancel keeps
      `.window`); closing a design and showing it again gives one window; with a design tab selected, a waiting session
      still notifies and `openSettings` selects the Sessions tab first; Cmd+Shift+[ / ] are disabled while a design is
      key and the Ctrl+Tab monitor ignores design windows.
- [x] Every new string in `Support/en.lproj` and `Support/de.lproj`; localization, accessibility, contrast and
      Motion tests green; icon-only controls labeled; every design action also in the menu bar.
- [x] Stellwerk's code never uses `httpCookieStore`, `fetchDataRecords`, `removeData(ofTypes`, `WKUserScript`,
      `addUserScript`, `WKScriptMessageHandler`, `evaluateJavaScript`, `callAsyncJavaScript`, `isInspectable = true`;
      it calls `load` only with the linked URL (one call site: open and Reload); page-initiated navigations pass
      `DesignNavigationPolicy`; `isFraudulentWebsiteWarningEnabled = false` (grep check in the audit).
- [x] CLAUDE.md hard limits, system boundary and write-path rule, and README > Privacy, describe the exception
      exactly: user-opened design view, that the page loads what claude.ai loads, third-party content included (observed hosts
      from T1 as examples), the sign-in cookies WebKit keeps in
      Stellwerk's own store (path, removable in Settings, not removed with the app), Stellwerk's code reads no
      cookies or storage and injects no script, `.claude/design.json` is Stellwerk's own file (not Claude Code
      configuration), create-only in the main checkout plus the one `info/exclude` line.
- [x] `docs/release-testplan.md` has a "Design view (M7)" section (public and private artifact, sign-in kept after
      restart, data removal, link entry, existing file untouched, tab mode
      (tab bar shows Sessions plus one tab per design, drag a tab out, Ctrl+Tab in the Sessions tab switches sessions
      and in a design tab the window tab, Cmd+Shift+D from the Sessions tab selects the design tab, a session turning
      waiting while a design tab is in front notifies, with the system setting "Prefer tabs: Always" and the Stellwerk
      setting off a design still opens as its own window), file absent from `git status`, main window closed
      with a design window open quits after the confirmation, Developer ID signed bundle under the hardened runtime);
      docs/README.md describes unit, flow and the terms.
- [x] Roadmap task ticked; green `VERIFY_LEVEL=quick node .claude/verify.js` on the final tree.

## Post-merge checks

- `git status` on `main` clean, plan documents archived by the merge commit.

## Open questions

None. T1 (2026-12-09) fixed the navigation rules: the main frame stays on `https://claude.ai`, every other https
  host and every https new-window request opens in the default browser; subframes allow https and `about:`.
  Google, Apple and SSO sign-in are therefore not offered inside the view (developer decision 2026-12-09).
