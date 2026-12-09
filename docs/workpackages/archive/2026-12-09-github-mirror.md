# Public GitHub mirror (snapshot CI job, privacy gate, gitleaks, site/)

Implementation plan: [2026-12-09-github-mirror](../plans/2026-12-09-github-mirror.md)

## Goal

Publish Stellwerk's source on the public GitHub repository `https://github.com/RenNagasaki/Stellwerk` (branch `main`)
from GitLab CI, so the AGPL source URL already written in `README.md` and `tools/third-party/header.md` resolves to the
source of every release, and list the project on the website through `site/`. This unblocks the M7 task "Signed and
notarized build" (release gate item "The source URL ... resolves to the public repository with the release source").

## Starting point

- Origin is the self-hosted GitLab (`private/stellwerk`); no `.gitlab-ci.yml`, no pipelines, no tags. The GitHub
  repository exists, is public and empty.
- `README.md` and `tools/third-party/header.md` already name `https://github.com/RenNagasaki/Stellwerk`.
- `tools/release.sh` records `commit=` and `tree=` (GitLab commit and its tree) in `dist/<name>.txt`.
- Privacy scan (`privacy-scan.js --tree HEAD` and `--history`) is clean on the current `main`.
- Template: the sibling repo unduck (snapshot mirror `mirror:github`, `tools/ci/github-snapshot.sh`, `gitleaks`,
  `privacy-gate` in tree mode, `site-check` include, `site/`).
- The GitLab runners are Linux (per the unduck CI header); Stellwerk's build and tests need macOS.

## Scope

- `tools/ci/github-snapshot.sh`: builds the snapshot tree (tracked tree of HEAD without any `CLAUDE.md`, without
  `docs/plans/` and `docs/workpackages/`, which describe the developer's local planning tools), refuses files under
  `.claude/` other than `.claude/verify.js` and any tracked text containing `CI_SERVER_HOST` (required in CI mode,
  checked when set in `--tree` mode). Two modes: default (CI) makes a parentless commit of that tree on branch
  `snapshot` and checks it out; `--tree` only prints the snapshot tree hash and leaves HEAD, index and working tree
  untouched (used by `release.sh`).
- `.gitlab-ci.yml`: includes `privacy-gate` and `site-check` templates from `private/claude`; stages
  `[test, privacy, mirror]`; jobs `gitleaks` (tracked tree), `privacy-gate` (tree mode on the snapshot) and
  `mirror:github` (main forced but only while the pipeline commit is still the head of GitLab `main`, tags never
  forced, target fixed in the file, credentials only via the credential helper from `GITHUB_USER`/`GITHUB_PAT`), on
  the default branch and on tags. Header comment says why there is no build or test job.
- `.gitleaks.toml` (default rules).
- `tools/release.sh`: records `snapshot_tree=` (from `github-snapshot.sh --tree`) next to `commit=` and `tree=`;
  dry run shows it.
- `Tests/scripts/github-snapshot-test.sh`, run by `.claude/verify.js`.
- `site/`: `meta.json` (type `oss`, slug `stellwerk`, macOS 15, `AGPL-3.0-only` as `tools/third-party/header.md`
  states version 3, source/issues/download on GitHub), `en.md`, `de.md` (features, problem/solution, how-it-works,
  install from the GitHub Releases ZIP, requirements, faq), `images/icon.png` rendered from `tools/icon/icon.svg` at
  1024 px without metadata. Only true statements, the design view exceptions included; no screenshots. The developer
  chose the download link now: the website shows it before the first release exists.
- `docs/release-testplan.md`: the source URL gate check names how it is proven (GitLab tag commit equals the record's
  `commit=`, the GitHub tag's tree equals the record's `snapshot_tree=`).
- `CLAUDE.md` (Commands: CI and mirror instead of "No CI yet", verify line), `docs/README.md` (routing for
  `tools/ci/`, `site/`, `Tests/scripts/`), roadmap tick.

## Out of scope

- The notarized release build, the GitHub release upload and the release test plan run (next session).
- Any build or test job in CI and the `ci-verify: full` marker (no macOS runner).
- Full history mirror; any change to existing history.
- Screenshots or hero image in `site/`.
- Full Disk Access hint, new app features.
- One-time GitLab/GitHub setup (CI variables, PAT scope, job-token allowlists) and the push: the developer's steps,
  listed in Post-merge checks.

## Acceptance criteria

- [x] `Tests/scripts/github-snapshot-test.sh` passes and is a step of `node .claude/verify.js`; each case was seen red once by a deliberate mutation of the script (recorded in the session outcome)
- [x] `sh tools/ci/github-snapshot.sh --tree` on the plan tree prints a tree whose `git ls-tree -r --name-only` equals `git ls-files` minus every `CLAUDE.md`, `docs/plans/` and `docs/workpackages/`
- [x] `glab ci lint` accepts `.gitlab-ci.yml`
- [x] `.gitlab-ci.yml`: `mirror:github` needs `gitleaks` and `privacy-gate`, pushes `snapshot:refs/heads/main --force` to `https://github.com/RenNagasaki/Stellwerk.git` only when `CI_COMMIT_SHA` is the current head of GitLab `main`, pushes tags without force; no credential appears in a URL or a command echo
- [x] `node "$CLAUDE_CONFIG_DIR/tools/site-check.js" .` exits 0 and every warning it prints is reviewed and named in the session outcome
- [x] `node "$CLAUDE_CONFIG_DIR/tools/privacy-scan.js" . --tree HEAD` and `--tree <snapshot tree of the plan tree>` are clean
- [x] `tools/release.sh --dry-run --test-build` with `STELLWERK_SIGN_IDENTITY` taken from the keychain into a variable (never printed) shows the `snapshot_tree` line; the real-run code writes `snapshot_tree=` to the record (read; the real run is the next session)
- [x] Every statement in `site/en.md` and `site/de.md` matches `README.md` or the code, including the design view exceptions; `de.md` uses "du" and the terms of `docs/README.md` > Localization
- [x] `CLAUDE.md`, `docs/README.md` and `docs/release-testplan.md` describe the mirror; roadmap task ticked
- [x] Green `VERIFY_LEVEL=quick node .claude/verify.js` for exactly the final tree

## Post-merge checks

- Before the developer's push (developer steps, reported as a list): group variables `GITHUB_USER`/`GITHUB_PAT` exist
  and the PAT may push to `RenNagasaki/Stellwerk`; if they are protected, `main` and a release tag pattern (e.g. `v*`)
  are protected in `private/stellwerk`; Issues are enabled on the GitHub repo; `WEBSITE_PROJECT` is visible to
  `private/stellwerk`; the website project is in `private/stellwerk`'s job-token allowlist; `private/claude` allows
  the `private` group.
- After the push: the `main` pipeline is green (`glab ci get -b main`), `gitleaks` included (it never ran locally: no
  local gitleaks), GitHub `main` holds one parentless commit whose tree equals `sh tools/ci/github-snapshot.sh --tree`
  of the pushed commit, and `update-website` ran.

## Open questions

None.
