# Terminal file drop and accept first click

Implementation plan: [2026-12-09-terminal-drop-first-click](../plans/2026-12-09-terminal-drop-first-click.md)

## Goal

Two usability fixes the developer reported:
1. Dropping a file (e.g. a screenshot) onto a session terminal inserts its path the way Terminal.app does, so
   Claude Code can attach the image. Today the terminal registers no drag types and a file drop does nothing.
2. When Stellwerk is not the active app, one click on a pane header, tab, sidebar row or terminal both activates
   the window and performs the click. Today the first click only activates (macOS default), so every switch needs
   two clicks. This is a setting "Accept first click", default on.

## Starting point

- SwiftTerm 1.99.5 `MacTerminalView` registers no dragged types and does not override `acceptsFirstMouse`
  (docs/m0-spike.md, "Drag over a terminal"). `SessionTerminalView` (Sources/StellwerkApp/TerminalViews.swift)
  subclasses `LocalProcessTerminalView`; `TerminalHostView` notes clicks through a local mouse monitor.
- Session drags use the custom type `stellwerk.session-reference` (conforms to public.data only) with SwiftUI
  `dropDestination` on panes and areas; a session dropped on a terminal must type nothing.
- The main window content is `NSHostingController(rootView: RootView(model:))` in AppDelegate.swift.
- Settings live in `AppSettings` (Core, lenient Codable, workspace.json version 2), edited in SettingsSheet with a
  draft that applies on Save.
- Hard limit in CLAUDE.md and docs/m0-spike.md: "Never send keystrokes the user did not type".

## Scope

- Core: a pure function that turns dropped file paths into the inserted text: each path backslash-escaped
  (decided per grapheme cluster (`Character`), so NFC and NFD names behave the same: every character except
  letters and digits and `_ . / - + , @ : % =` gets a backslash), paths joined by
  one space, one trailing space. Paths that contain a control character (C0 incl. LF/CR/TAB, DEL, C1) are left
  out; when none is left the result is nil and the drop is refused. The set is Stellwerk's own (no published
  Terminal.app list exists); it is shell-safe and Claude Code unescapes backslashes in pasted paths (checked in T4).
- App: `SessionTerminalView` registers for file URLs only. It accepts a drag only when the pasteboard holds at
  least one file URL and its session process runs. On drop it inserts the text with SwiftTerm's public
  `pasteText(_:)` (bracketed when Claude Code enabled bracketed paste, sanitized like a clipboard paste, so the
  text is never seen as typed keys), selects the dropped-on session and takes focus. The drop decision and the
  text are computed by a small testable type (`TerminalDrop`) fed with the pasteboard and a live check; the live
  check is a closure reading `AppModel.isLive(token)` at every drag callback, so an ended session is never stale. Non-file drags
  (session references) are not accepted by the terminal and keep reaching the SwiftUI drop targets.
- Setting `acceptFirstClick: Bool` in `AppSettings` (default true, lenient decode, round trip), a switch with a hint
  in the Settings sheet (en + de), applied live after Save: SwiftUI `.allowsWindowActivationEvents(setting)` on
  the RootView content and on every sheet and popover content shown from it (RootView sheets, SideBySideView layout
  sheet, PlusMenu popover). Alerts are system dialogs and stay as they are.
- The terminal itself keeps AppKit's default (`acceptsFirstMouse` false): the existing local mouse monitor already
  sees the activating click and selects the session, so one click switches to a terminal; letting the click reach
  SwiftTerm would also clear a text selection or send a mouse report to Claude Code. T3 checks this in the app.
- Fallback when the spike in T3 shows that `allowsWindowActivationEvents` does not reach custom ButtonStyle buttons
  or `onTapGesture` rows: an `NSHostingView` subclass as the main window content view whose `acceptsFirstMouse`
  returns the setting (same setting, same tests); sheets and popovers have their own hosting views, so with the
  fallback they keep the macOS default and the test plan row says so.
- Hard limit text extended in CLAUDE.md, docs/m0-spike.md, README.md (if it states the rule) and site/en.md,
  site/de.md: Stellwerk sends only text the user typed, pasted or dropped, plus the continue prompt as a launch
  argument (the CLAUDE.md sentence "the only text Stellwerk hands to Claude Code is the continue prompt" is reworded
  the same way). The release test plan row "No keystroke typed by Stellwerk" is reworded the same way.
- Real `claude` check: a dropped image path (plain and with spaces) becomes an image attachment in Claude Code's
  prompt, including a path with `'`, `(`, `&` and a non-ASCII name; also a screenshot dragged from the floating
  screenshot thumbnail (if it delivers no file URL it stays out of scope); noted in docs/m0-spike.md together with
  whether Claude Code enables bracketed paste and mouse tracking.
- Stop rule: if the app check in T3 shows that one click on a terminal of an inactive window does not select it,
  stop and report before changing the terminal's first-click behaviour.
- Release test plan rows for both features.

## Out of scope

- Drops of plain text, web URLs, image data without a file (browser image drags without a file URL, file promises).
- Design windows (WKWebView handles its own first click) and alerts.
- First click passed through into SwiftTerm (terminal keeps AppKit's default, see Scope).
- Any change to session drag and drop between sidebar, tabs and panes.
- A drop while a Claude Code dialog (permission, trust) has focus is the user's action, like in Terminal.app; no
  special handling.

## Acceptance criteria

- [x] Core escaping tests with concrete strings: plain path, spaces, an NFC and an NFD `ä` name (both unescaped), `'`, `"`, `$`, `&`, `(`, `!`, `*`, a backtick,
  a non-ASCII name (kept unescaped), `+ , @ : % =` (kept), several paths (order kept, one space between, trailing
  space), a path with LF and one with ESC (left out), only control-character paths and an empty list (nil).
- [x] `TerminalDrop` tests on a private named `NSPasteboard`: file URLs with a live session -> accept and the
  expected text; session reference type only, plain string only, web URL only -> refuse; session not live -> refuse.
- [x] `SessionTerminalView` registers exactly `.fileURL` (test reads `registeredDraggedTypes`); its
  `performDrop(from: NSPasteboard) -> Bool` entry point (called by `performDragOperation`) returns true and selects
  the dropped-on session for a file URL drop on a non-selected stub `claude` session, false and no selection
  change for a session reference.
- [x] `AppSettings.acceptFirstClick` defaults to true, decodes leniently (missing or wrong type -> true), round
  trips false; Settings sheet Save applies it and Cancel does not (tests with concrete values).
- [x] RootView content, its sheets, the layout sheet and the PlusMenu popover apply `.allowsWindowActivationEvents`
  bound to the setting (or the fallback hosting view, if the spike chose it).
- [x] New strings in en and de; localization tests green.
- [x] Real `claude` run checked: dropped image path becomes an attachment; bracketed paste and mouse tracking
  noted in docs/m0-spike.md (if it does not become an attachment: stop and report before finishing).
- [x] Hard limit wording updated in CLAUDE.md, docs/m0-spike.md (incl. the drag row at line 104), site/en.md,
  site/de.md, README.md where it states it, and the release test plan row.
- [x] Settings switch sits in a new "Window" section of the Settings sheet; release test plan rows go into the M7
  section.
- [x] Release test plan rows: file drop (single, several, path with spaces) becomes the escaped path / attachment;
  drop on an ended session does nothing; session drop on a terminal types nothing and still makes a column in side
  by side; with the setting on, one click on a pane header / tab / sidebar row / plus button of an inactive
  Stellwerk acts at once, with it off the first click only activates; one click on a terminal of an inactive
  Stellwerk selects that session in both settings.
- [x] Developer checked both features in the built app.
- [x] Green `VERIFY_LEVEL=quick node .claude/verify.js` on the final tree.

## Post-merge checks

- Full verify on main per the no-CI rule when the session's work on main is done.

## Open questions

None.
