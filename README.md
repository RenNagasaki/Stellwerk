<p align="center"><img src="site/images/icon.png" width="96" height="96" alt=""></p>
<h1 align="center">Stellwerk</h1>

Stellwerk is a native macOS app to start, watch and group many Claude Code CLI sessions.

> Stellwerk is an independent open source project and is not affiliated with, endorsed by or sponsored by Anthropic. Claude and Claude Code are trademarks of Anthropic.

## Requirements

- macOS 15 or later
- The official `claude` CLI, installed and logged in
- git 2.45 or later, for the changes view and worktrees

## Install

Download the release ZIP and move `Stellwerk.app` to Applications before the first start. The release is signed with a Developer ID and notarized by Apple.

## Features

- Sessions run in an embedded terminal.
- Groups and a sidebar organize sessions by project.
- Tabs, side by side and an overview show many sessions at once.
- A waiting list and notifications tell you which sessions need you.
- A limit display and auto resume handle usage limits.
- Pause and resume end and restart sessions.
- History and restore bring back earlier sessions, also after a restart.
- A changes view shows what a session changed in its folder.
- Own worktree: start a session in a new git worktree.
- Design view: show a project's Claude Design artifact (linked in `.claude/design.json`) in its own window, or as a tab next to the sessions.

## How it works

- Stellwerk launches only the installed `claude` CLI.
- Per-session hooks are passed through `--settings`. Your Claude Code configuration is never written.
- Your own status line command keeps running behind a wrapper.
- `claude agents --json` serves as an activity probe.
- For the token figure (including subagents) Stellwerk reads the session's Claude Code transcript files read-only; the path comes from the status line.
- git is used read-only. Snapshots live only in Stellwerk's own Application Support folder. `git worktree add` runs only when you ask for an own worktree, and then the repository's own hooks run.
- Linking a design is the only other write to a project: Stellwerk creates `.claude/design.json` (only the `url`) in the main checkout, never overwrites an existing one, and adds one line `.claude/design.json*` to the repository's `info/exclude` so git ignores it. The file is Stellwerk's own, not Claude Code configuration.
- Under the hardened runtime, `DYLD_*` environment variables are not passed on.

## Privacy

- No telemetry and no analytics.
- Stellwerk itself makes no network requests. Network traffic comes from the `claude` CLI, from git commands you trigger and from the design view.
- Stellwerk never reads, stores or sends login tokens itself and never calls Anthropic endpoints itself.
- From Claude Code's transcript files Stellwerk takes only the token counts of each answer; it stores and sends nothing of them.
- Exception, the design view: when you open it, an embedded WebKit view shows the linked `https://claude.ai/artifact/<id>`. The page loads whatever claude.ai loads, third-party content included (for example the artifact sandbox on `claudeusercontent.com` and a sign-in captcha). You sign in by e-mail code inside the view; links to other sites open in your browser. WebKit keeps the claude.ai sign-in in Stellwerk's own data store under `~/Library/WebKit/<Stellwerk's bundle id>/WebsiteDataStore/`. Stellwerk's code never reads cookies or web storage and injects no script. Safe Browsing lookups are off in this view. The store is not removed when you delete the app: use Settings > Remove design view sign-in data first.

Local data in `~/Library/Application Support/Stellwerk/`:

- `workspace.json`: groups, layouts, UI state, settings and known projects
- `sessions.json`: session history, current runs and the restore offer
- `sessions.lock`: held by the running app instance
- `snapshots/`: git snapshot objects for the changes view

Independent sessions each get their own folder under `~/claude-sessions` (default, changeable in the settings), named `<yyyy-MM-dd>-<name>`.

While the app runs, a socket and per-session settings files for the hooks live in the system temporary folder.

## Build from source

```
swift build
tools/make-app.sh      # ad hoc signed app in dist/
node .claude/verify.js # build, tests, bundle check
```

A release build uses `tools/release.sh` with the variables `STELLWERK_SIGN_IDENTITY` and `STELLWERK_NOTARY_PROFILE`.

## Languages

English and German.

## Source and license

Stellwerk is licensed under AGPL-3.0, see [LICENSE.md](LICENSE.md). Third-party licenses are in `THIRD_PARTY_NOTICES.md` inside the app.

Source code: https://github.com/RenNagasaki/Stellwerk
