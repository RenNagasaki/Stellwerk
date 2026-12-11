---
tagline: Start, watch and group many Claude Code sessions in one native Mac app.
summary: Stellwerk is a free, open-source macOS app for developers who run many Claude Code CLI sessions in parallel across their projects.
---

## features

- **Embedded terminal:** Every session runs the installed `claude` CLI in its own terminal inside the app.
- **Groups and sidebar:** Sessions are sorted by group, project or status, with search and drag between groups.
- **Many at once:** Tabs, side-by-side columns and an overview show many sessions at the same time.
- **Waiting for you:** A waiting list, notifications and the Dock badge tell you which sessions need you.
- **History and restore:** Ended sessions can be resumed, and open sessions can be restored after a restart.
- **Changes and worktrees:** A changes view shows what a session changed, and a session can start in its own git worktree.

## problem

With many Claude Code sessions in separate terminal windows across several projects, it is hard to see which one is working, which one waits for an answer and which one has finished.

## solution

Stellwerk gathers all sessions in one window, shows the status of each one from Claude Code's own signals and points you to the sessions that need you.

## how-it-works

1. **Installed CLI only:** Stellwerk launches only the installed `claude` CLI and passes per-session hooks through `--settings`.
2. **Status from Claude Code:** Hooks, the status line and `claude agents --json` tell Stellwerk what each session is doing.
3. **Terminal stays in charge:** You type into Claude Code's own terminal interface; Stellwerk sends only what you type, paste or drop there (a dropped file arrives as its path).

## install

1. Install the `claude` CLI and log in once in a terminal.
2. Download the newest Stellwerk ZIP from the releases page and unzip it.
3. Move `Stellwerk.app` to your Applications folder and start it.

## requirements

- macOS 15 or later
- The `claude` CLI, installed and logged in
- git 2.45 or later, for the changes view and worktrees

## faq

### Is Stellwerk made by Anthropic?

No. Stellwerk is an independent open source project and is not affiliated with, endorsed by or sponsored by Anthropic.

### Does Stellwerk read or send my login tokens?

No. Stellwerk never reads, stores or sends login tokens and has no telemetry. The design view, when you open it, signs in to claude.ai inside its own web view; you can remove that data in the settings.

### Does Stellwerk change my Claude Code configuration?

No. It writes to a project only when you link a design there (`.claude/design.json` and one line in git's `info/exclude`) and runs `git worktree add` when you ask for an own worktree.
