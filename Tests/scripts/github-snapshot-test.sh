#!/bin/sh
# Tests tools/ci/github-snapshot.sh in throwaway repos. Usage: sh Tests/scripts/github-snapshot-test.sh
set -eu

script="$(cd "$(dirname "$0")/../../tools/ci" && pwd)/github-snapshot.sh"
base="$(mktemp -d)"
trap 'rm -rf "$base"' EXIT INT TERM

# The developer's global git config (hooks path, signing) must not reach the throwaway repos.
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.org GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.org
unset CI_SERVER_HOST CI_COMMIT_TAG CI_COMMIT_SHORT_SHA GITLAB_USER_NAME GITLAB_USER_EMAIL GIT_INDEX_FILE GIT_DIR 2>/dev/null || true

failures=0
pass() { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; failures=$((failures + 1)); }

g() { git -c core.hooksPath=/dev/null -c init.defaultBranch=main "$@"; }

# new_repo <name> <file>... ; creates a committed repo with the given files under $base/<name>
new_repo() {
  dir="$base/$1"; shift
  mkdir -p "$dir"
  g -C "$dir" init -q
  for f in "$@"; do
    mkdir -p "$dir/$(dirname "$f")"
    echo "content of $f" > "$dir/$f"
  done
  g -C "$dir" add -A
  g -C "$dir" commit -q -m init
  echo "$dir"
}

files_of() { git -C "$1" ls-tree -r --name-only "$2" | tr '\n' ' '; }

# run <dir> <args...>: sets out, err, code; run_ci does the same with CI_SERVER_HOST set for that call only
run() {
  dir="$1"; shift
  code=0
  out="$( (cd "$dir" && sh "$script" "$@") 2>"$base/err")" || code=$?
  err="$(cat "$base/err")"
}
run_ci() {
  dir="$1"; shift
  code=0
  out="$( (cd "$dir" && CI_SERVER_HOST=gitlab.example.org sh "$script" "$@") 2>"$base/err")" || code=$?
  err="$(cat "$base/err")"
}

full="$(new_repo full CLAUDE.md sub/CLAUDE.md .claude/verify.js a.txt docs/plans/p.md docs/workpackages/w.md docs/README.md)"
expected=".claude/verify.js a.txt docs/README.md "

echo changed > "$full/a.txt"
echo new > "$full/untracked.txt"
before="$(cd "$full" && git rev-parse HEAD; git symbolic-ref -q HEAD; git ls-files -s; git status --porcelain)"
run "$full" --tree
dirty_code="$code"; dirty_tree="$out"
after="$(cd "$full" && git rev-parse HEAD; git symbolic-ref -q HEAD; git ls-files -s; git status --porcelain)"
g -C "$full" checkout -q -- a.txt
rm "$full/untracked.txt"

run "$full" --tree
if [ "$code" = 0 ] && [ "$(files_of "$full" "$out")" = "$expected" ]; then pass "tree mode drops CLAUDE.md and plan documents"
else fail "tree mode drops CLAUDE.md and plan documents" "exit $code, files '$(files_of "$full" "$out" 2>/dev/null || true)'"; fi
clean_tree="$out"

if [ "$dirty_code" = 0 ] && [ "$dirty_tree" = "$clean_tree" ] && [ "$before" = "$after" ]; then pass "tree mode leaves a dirty checkout untouched"
else fail "tree mode leaves a dirty checkout untouched" "exit $dirty_code, tree '$dirty_tree' vs '$clean_tree'"; fi

run_ci "$full"
head="$(git -C "$full" rev-parse HEAD)"
parents="$(git -C "$full" rev-list --parents -n 1 "$head" | wc -w | tr -d ' ')"
branch="$(git -C "$full" symbolic-ref -q --short HEAD || true)"
if [ "$code" = 0 ] && [ "$parents" = 1 ] && [ "$branch" = snapshot ] && [ "$(git -C "$full" rev-parse 'HEAD^{tree}')" = "$clean_tree" ]; then
  pass "CI mode commits the same tree without a parent on branch snapshot"
else fail "CI mode commits the same tree without a parent on branch snapshot" "exit $code, parents $((parents - 1)), branch '$branch', err '$err'"; fi

plain="$(new_repo plain a.txt)"
run "$plain" --tree
if [ "$code" = 0 ] && [ "$(files_of "$plain" "$out")" = "a.txt " ]; then pass "repo without CLAUDE.md"
else fail "repo without CLAUDE.md" "exit $code, err '$err'"; fi

dotclaude="$(new_repo dotclaude a.txt .claude/verify.js .claude/settings.json)"
run "$dotclaude" --tree
tree_code="$code"
run_ci "$dotclaude"
if [ "$tree_code" = 1 ] && [ "$code" = 1 ] && echo "$err" | grep -q -x '.claude/settings.json'; then pass "other .claude/ files are refused in both modes"
else fail "other .claude/ files are refused in both modes" "exit $tree_code/$code, err '$err'"; fi

host="$(new_repo host a.txt)"
echo "see https://GitLab.Example.org/x" > "$host/b.txt"
g -C "$host" add b.txt && g -C "$host" commit -q -m host
run_ci "$host" --tree
with_code="$code"; with_err="$err"
run "$host" --tree
if [ "$with_code" = 1 ] && echo "$with_err" | grep -q -x 'b.txt' && [ "$code" = 0 ]; then pass "host name refused when CI_SERVER_HOST is set, unchecked in tree mode without it"
else fail "host name refused when CI_SERVER_HOST is set, unchecked in tree mode without it" "exit $with_code/$code, err '$with_err'"; fi

run "$plain"
if [ "$code" = 1 ] && [ "$(git -C "$plain" symbolic-ref -q --short HEAD)" = main ]; then pass "CI mode requires CI_SERVER_HOST"
else fail "CI mode requires CI_SERVER_HOST" "exit $code"; fi

run "$plain" --bogus
bogus="$code"
run "$plain" --tree extra
if [ "$bogus" = 2 ] && [ "$code" = 2 ]; then pass "bad arguments exit 2"
else fail "bad arguments exit 2" "exit $bogus/$code"; fi

if [ "$failures" -ne 0 ]; then
  echo "github-snapshot-test: $failures failed"
  exit 1
fi
echo "github-snapshot-test: all passed"
