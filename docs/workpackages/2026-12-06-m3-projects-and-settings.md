# M3: projects and settings (plus menu, new project, independent sessions, settings, empty state)

Implementation plan: [2026-12-06-m3-projects-and-settings](../plans/2026-12-06-m3-projects-and-settings.md)

## Goal

Starting a session no longer means picking a folder in the system panel every time. Stellwerk remembers projects
(folder and group), offers them in a plus menu, starts "independent" sessions without a project in their own
folder under `~/claude-sessions`, can derive groups from a main folder's structure, has a settings screen (main
folder, independent folder, group mode, notification switches, token and dollar display) and a first start screen
that explains these entry points. This is milestone M3 of docs/ROADMAP.md; all five M3 roadmap tasks are ticked
by this plan.

## Starting point

- M2 on main (e641bb1). `AppModel` holds sessions in start order, `[token: SessionController]` routing, selection,
  membership (`[token: GroupID]`) and user names in memory. `WorkspaceState` (version 1) persists groups, layouts
  and UI state through `WorkspaceStore` / `FileWorkspaceStore` in
  `~/Library/Application Support/Stellwerk/workspace.json`; a file with a higher version is read as defaults and
  never overwritten in that run.
- "New session" (Cmd+N, sidebar and rail button, overview button, empty view "Choose folder") opens `NSOpenPanel`
  through `FolderPicking`; the new session joins the selected session's group.
- Sidebar sections: user groups in order, then Ungrouped (only when non-empty). Layout sources: all open, group,
  ungrouped, waiting only. Header, sidebar rows, panes and overview cards always show tokens; header and panes
  also the cost.
- Claude Code shows its trust dialog in every folder that is not trusted yet (m0-spike.md); Stellwerk never
  writes Claude Code's configuration, so it cannot pre-trust a folder.
- Decisions of this session (developer, 2026-12-06): the new project dialog has its own folder browser as
  designed ("Other folder..." opens the system panel); Cmd+N asks an optional name for an independent session in
  a small sheet; folder groups whose folder vanishes, or all of them when the mode switches to manual, become
  manual groups; settings and known projects go into `workspace.json` version 2.

## Scope

1. **Plus menu** (sidebar header "+", rail "+", overview "New session"; design `PlusMenu.dc.html`): "New
   project..." (Cmd+O, subtitle "Choose folder and assign group"), "Independent session" (Cmd+N, subtitle "No
   project, e.g. ..."), then "Projects, recently used first": each known project with its label, its group name
   (or "no group") and "N open" when sessions of that folder are open. A click starts a session in that folder,
   in the project's group, as a tab. A project whose folder no longer exists is shown disabled with "folder
   missing". Each project row has a context menu "Remove from list" (the folder itself is never touched). The
   list scrolls beyond about 9 rows.
2. **Known projects** (persisted): path, group choice and last use. The group choice has three states: unset
   (never chosen: the group is resolved from the folder), none (the user chose "No group") and a group. A project
   is added or updated (group choice, last use) whenever a session starts through the new project dialog; a plus
   menu start only updates the last use. A dialog start records the shown choice: an explicit group or "No group",
   and unset when the user kept the detected folder group. At most 50 known projects are kept (least recently used
   dropped). When its group is dissolved the choice becomes none. Labels follow
   `ProjectLabels` (unique among known projects). Paths are compared after standardizing (symlinks resolved,
   no trailing slash); "inside a folder" compares whole path components.
3. **New project dialog** (Cmd+O, plus menu, empty state; design `NeueSession.dc.html`), a sheet:
   - "1 Project folder": the start folder is the main folder, else the last used folder, else the home folder
     (a missing one is skipped). Breadcrumb of the current folder, starting at `~` inside the home folder, else
     at `/`; each crumb navigates. "Other folder..." (system panel; the chosen folder becomes the
     current one and is selected). List of the current folder's subfolders (hidden folders and packages left out,
     sorted by name): a git repo shows "git . <branch>" (or the short commit when detached) and "N sessions open";
     a plain folder shows "folder . N repos" and a chevron to enter it; ".. back to <parent>" on top unless at the
     file system root. One click selects a row (repo or folder); double click on a plain folder enters it.
     Unreadable folders show an inline message instead of a list. Entries directly in the home folder get no repo
     count (avoids macOS privacy prompts for Documents, Desktop, Downloads before the user enters them). "Recent:"
     chips with the last 3 known projects navigate to the project's parent and select the project.
   - "2 Group": the group detected from the folder (folder group mode only; "detected from folder" tag), the
     existing groups with their open counts, "No group", "New group" (inline name field, created on start). The
     selection defaults to: the known project's group, else the detected group, else the selected session's
     group, else no group.
   - "3 Optional": session name (becomes the user name) and "Open as" Tab / Column beside.
   - Footer: chosen path -> group, Cancel, "Start session" (disabled without a selected folder or with an empty
     new group name; disabled while a start is running, so a double click starts once). Start records the known project, sets `lastFolder` to the parent of the chosen folder and
     starts the session (new sessions are always made visible as in M2; "Column beside" uses the M2
     open-as-column-beside path).
4. **Independent sessions** (Cmd+N, plus menu, empty state): a small sheet with an optional name and Start.
   The folder is `<independent root>/<yyyy-MM-dd>-<slug>` (Gregorian date in the user's time zone): slug = name
   lowercased, `ß` -> `ss`, diacritics folded, every run
   of characters outside `a-z0-9` replaced by `-`, trimmed of `-`, at most 40 characters; empty -> `session`;
   an existing folder gets `-2`, `-3`, ... (the folder is created exclusively, so two starts never share one).
   The root (default `~/claude-sessions`) and the folder are created by
   Stellwerk. A given name becomes the session's user name. An independent session belongs to no group by
   default and shows in its own "Independent" section (first in Groups sort; its header menu offers All side by
   side and Stop all, like Ungrouped; layout source "independent"; the right panel for a selected independent
   session shows the Independent counts with All side by side and Stop all). Every session is in exactly one
   bucket: a user group, Ungrouped or Independent; Ungrouped actions (Stop all, All side by side, layout source,
   panel counts) never include independent sessions. Dropping an independent session on the Independent or
   Ungrouped header puts it back into Independent; dropping a project session on the Independent header is
   refused. In Projects sort all independent sessions
   form one "Independent" section; their project label is "no project". It can be moved into a user group;
   moving it to Ungrouped puts it back into Independent. Whether a session is independent is fixed at launch
   (not derived from its path), so changing the root later does not reclassify open sessions.
5. **Settings** (Cmd+, and the app menu; design `Einstellungen.dc.html`), a sheet with Cancel / Save working on a
   draft. Header hint (agreed deviation from the design text): "Applies to new sessions. Open sessions keep
   running where they are." (Save can rescan folder groups and switches the usage display at once.)
   - Main folder, optional: path, "Change...", "Remove". Hint: the folder browser starts there, without it in the
     last used folder. "Remove" while detection is on switches the mode to manual (folder groups become manual).
   - Folder for independent sessions: path, "Change..." (never empty). Hint names the dated subfolders and that a
     CLAUDE.md in this folder applies to all independent sessions (confirmed in T0), and that trusting this folder
     once in Claude Code spares the trust question in every new independent session (confirmed in T0; Stellwerk
     does not do it for the user).
   - Groups from folder structure: two cards "Create groups yourself" / "Detect folders as groups" with the
     designed trees (cards disabled for detection while no main folder is set). In detection mode a list
     "Detected groups . N" with name mode "Folder name" / "Whole path" and "Rescan"; each row: name, path relative
     to the main folder, "N repos". The list is a preview of the draft (main folder and mode); Save in detection mode always
     rescans and applies that result, so "Rescan" followed by Save picks up new repos.
   - Notifications: Session waits for you, Session is done, Error, Limit reached, Play sound, Resume
     automatically after the limit. Stored only (delivery is M4). Hint as designed.
   - Usage per session: "Show token usage", "Also convert to dollars" (enabled only while tokens are shown).
     Hint: the dollar value is an estimate at API list price. Applied at once after Save everywhere tokens or cost
     are shown (sidebar rows, tab header, panes, overview cards). Defaults: tokens on, dollars off.
6. **Groups from folders**: a folder below the main folder that is not a git repo and directly contains at least
   one git repo becomes a group (repos directly in the main folder stay ungrouped; a folder with only plain
   subfolders is no group). A folder is a git repo when it contains `.git` (folder or file). Scan: breadth first in
   sorted order, at most 6 levels below the main folder, at most 5000 folders, hidden folders, packages and
   symlinks are skipped, repos are not entered; it runs off the main actor. A scan that hit a cap or could not
   read a subfolder is incomplete: it adds and updates groups but never turns a group manual. Name: folder name or path relative to the main folder (name
   mode); equal folder names get parent components added until unique (like project labels); a group the user
   renamed keeps its name. Reconcile with the stored groups: a new folder adds a group
   (next unused colour, appended in path order), a known folder updates its repo count and (if not renamed) its
   name, a folder no longer found (complete scan only) turns its group into a manual group. Switching the mode to
   manual turns all folder groups into manual groups. A manual group remembers the folder it came from; when that
   folder is detected again the group becomes a folder group again instead of a duplicate. A missing or unreadable main folder changes no group (the settings show
   "main folder not found"). Privacy-protected folders (`~/Desktop`, `~/Documents`,
   `~/Downloads`) are never entered unless the main folder is that folder or inside it, so the scan at start does
   not trigger macOS privacy prompts. The scan runs at app start and on every Save in detection mode; only the result of the newest scan started for the current settings is applied (the settings
   preview scan only fills the sheet). Folder groups can be renamed and recoloured but not dissolved (the group menu leaves out
   "Dissolve"). A session started in a folder inside a folder group's folder joins that group unless the dialog
   or the known project says otherwise.
7. **First start / empty state** (no session open; design `Leer.dc.html`): main area "Start your first session"
   with three cards: "1 optional Set main folder" (opens the system folder panel and saves the chosen folder as
   main folder; shows the folder when set), "2 New
   project" (opens the dialog), "or Independent session" (opens the name sheet); footer with Cmd+O, Cmd+N, Cmd+K.
   The sidebar shows "Your sessions appear here, sorted by groups." The empty state shows whenever no session is
   open, not only on the very first start.
8. **Menus and shortcuts**: File > New Project... (Cmd+O), New Independent Session (Cmd+N); app menu
   Settings... (Cmd+,). The plain "New session" folder panel entry is replaced by these. While a sheet, the rename
   sheet, a confirmation or a folder panel is open, these commands and the plus menu are disabled.
9. **Persistence**: `WorkspaceState` version 2 adds settings (main folder, independent root, group mode, name
   mode, notification switches, token and dollar display), known projects, `lastFolder` and the group origin
   (manual / folder path, custom name flag, repo count). A version 1 file loads with defaults for the new fields
   and is saved as version 2; a version 3 file stays read-only as before. Unknown enum values decode to
   defaults; a known project without a path is dropped; a folder group origin without a path decodes as manual.
10. **Localization**: every new string in en and de; counted strings ("N open", "N repos", "N sessions open",
    "Detected groups . N") in `Localizable.stringsdict`.

## Out of scope

- Delivering notifications, Dock badge, waiting column, pause, limit resume (M4; M3 only stores the switches).
- History, restore of open sessions after a restart, worktree warning (M5). Known projects and settings persist;
  open sessions still do not survive a restart.
- Writing anything into Claude Code's configuration (also no pre-trust of the independent root) or into a
  project folder. Stellwerk only creates the independent root and the session folders inside it.
- Creating a git repo or cloning in the new project dialog.
- GUI automation of manual checks (backlog).
- Cleaning up independent session folders (they stay on disk; history is M5).

## Acceptance criteria

- [x] Workspace v2: round trip of every new field; a recorded v1 file loads with groups and layouts intact and
      default settings and saves as version 2; version 3 stays read-only; unknown enum values and entries without
      a path decode as specified (core tests).
- [x] Folder groups: scan of a temp tree (repos at several depths, a repo directly in the main folder, a hidden
      folder, a symlink, a nested repo inside a repo, a folder with only plain subfolders) yields exactly the
      expected groups with repo counts; depth and folder caps mark the scan incomplete; reconcile covers new,
      renamed (kept name), vanished (turns manual), incomplete scan (nothing turns manual), mode switch to manual
      and back (no duplicate), equal folder names (unique names), missing main folder (no change), name mode
      change (core tests). Dissolve of a folder group is refused.
- [x] Folder listing: subfolders sorted, hidden and packages left out, branch from `.git/HEAD` (branch,
      detached (40 and 64 hex), branch with `/`, `.git` file of a worktree), repo count of a plain folder, no
      count in the home folder, unreadable folder -> error (core tests).
- [x] Independent folder: slug rules (umlauts, punctuation runs, 40-char cut, empty -> `session`), collision
      suffix, exclusive creation, Gregorian date in a given time zone, folder created under a root that did not
      exist (core tests).
- [x] Known projects: add, update group choice and last use, path standardizing, order recently used first,
      remove, choice none after dissolve, group resolution (group, none, unset -> nearest folder group by path
      components, else none) (core tests).
- [x] Buckets: every session in exactly one of group / Ungrouped / Independent; Ungrouped never contains an
      independent session (core tests). Sidebar sections: Independent first in Groups sort and only when non-empty, one Independent section in
      Projects sort, moving an independent session to Ungrouped shows it in Independent again, search; layout
      source `independent` resolves and round-trips (core tests).
- [x] Usage display: tokens off -> no tokens and no cost; tokens on, dollars off -> tokens only; both on ->
      tokens and cost (core test of the shared formatter; every view uses it).
- [x] App level (`StellwerkAppTests` with test doubles): plus menu entry starts a session in the project folder
      and group and updates last use; the new project flow records the project and starts the session as tab
      and as column beside; Cmd+N flow creates `<root>/<date>-<slug>` and starts the session there with the
      user name; settings Save applies the draft and Cancel discards it; "Remove" main folder with detection switches
      to manual; Stop all of Ungrouped leaves independent sessions running; commands are disabled while a sheet is
      open; dissolve is not offered for a folder
      group; a session started inside a folder group's folder joins it.
- [x] End to end with the stub `claude`: an independent session starts in its created folder and reports hooks
      under its launch token.
- [x] T0 results recorded in `docs/m0-spike.md` (CLAUDE.md of the independent root, trust of a new subfolder,
      macOS privacy prompts of the ad hoc signed app when scanning or listing).
- [x] Every new UI string exists in en and de, counted strings in the stringsdicts (LocalizationTests green).
- [x] Manual checks with the bundled app recorded in `docs/m0-spike.md`: plus menu, new project dialog with
      browser and "Other folder...", independent session, settings incl. detected groups and Rescan, token and
      dollar switches, empty state, Cmd+O / Cmd+N / Cmd+, with a focused terminal, restart keeps settings and
      known projects.
- [x] All five M3 roadmap tasks ticked; `VERIFY_LEVEL=quick node .claude/verify.js` green on the final tree.

## Post-merge checks

- One full `node .claude/verify.js` run on `main` (no CI) is green.

## Open questions

None.
