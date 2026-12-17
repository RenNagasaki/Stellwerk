#!/bin/sh
# Builds the snapshot for the GitHub mirror: the tracked tree of HEAD without CLAUDE.md files and without the plan
# documents (docs/plans/, docs/workpackages/), which describe the developer's local tooling.
#
# Usage: github-snapshot.sh          CI mode: parentless commit of that tree, checked out as branch `snapshot`
#        github-snapshot.sh --tree   prints only the snapshot tree hash; HEAD, index and working tree stay untouched
#
# Exits 1 when the tree still holds files under .claude/ other than .claude/verify.js, or text naming the GitLab host
# (CI_SERVER_HOST: required in CI mode, checked in --tree mode when set; it never appears in a repo file).
set -eu

mode=commit
case "${1:-}" in
  "") ;;
  --tree) mode=tree ;;
  *) echo "usage: github-snapshot.sh [--tree]" >&2; exit 2 ;;
esac
[ "$#" -le 1 ] || { echo "usage: github-snapshot.sh [--tree]" >&2; exit 2; }

if [ "$mode" = commit ] && [ -z "${CI_SERVER_HOST:-}" ]; then
  echo "ERROR: CI_SERVER_HOST is not set (CI only, or set it by hand)" >&2
  exit 1
fi

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT INT TERM
index="$work/index"

# A private index keeps the checkout's own index untouched in both modes.
GIT_INDEX_FILE="$index" git read-tree HEAD
GIT_INDEX_FILE="$index" git rm --cached -r -q --ignore-unmatch -- '*CLAUDE.md' docs/plans docs/workpackages
tree="$(GIT_INDEX_FILE="$index" git write-tree)"

fail=0
git ls-tree -r -z --name-only "$tree" > "$work/files"
tr '\0' '\n' < "$work/files" | awk '/^\.claude\// && $0 != ".claude/verify.js"' > "$work/dot-claude"
if [ -s "$work/dot-claude" ]; then
  echo "ERROR: files under .claude/ in the snapshot (only .claude/verify.js is allowed):" >&2
  cat "$work/dot-claude" >&2
  fail=1
fi

if [ -n "${CI_SERVER_HOST:-}" ]; then
  status=0
  git grep -I -l -i -F -e "$CI_SERVER_HOST" "$tree" > "$work/hosts" || status=$?
  case "$status" in
    0) echo "ERROR: the GitLab host name appears in the snapshot:" >&2; sed "s|^$tree:||" "$work/hosts" >&2; fail=1 ;;
    1) ;;
    *) echo "ERROR: git grep failed (exit $status)" >&2; fail=1 ;;
  esac
fi
[ "$fail" = 0 ] || exit 1

if [ "$mode" = tree ]; then
  echo "$tree"
  exit 0
fi

commit="$(git -c user.name="${GITLAB_USER_NAME:-snapshot}" -c user.email="${GITLAB_USER_EMAIL:-snapshot@example.org}" \
  commit-tree "$tree" -m "Stellwerk ${CI_COMMIT_TAG:-${CI_COMMIT_SHORT_SHA:-snapshot}}")"
git checkout -q -B snapshot "$commit"
echo "snapshot $commit: $(tr -cd '\0' < "$work/files" | wc -c | tr -d ' ') files"
