#!/usr/bin/env bash
# Signed release ZIP in dist/. Options: --notarize, --dry-run, --test-build.
# Env: STELLWERK_SIGN_IDENTITY (Developer ID Application), STELLWERK_NOTARY_PROFILE (notarytool keychain profile).
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

notarize=0
dry_run=0
test_build=0
for arg in "$@"; do
  case "$arg" in
    --notarize) notarize=1 ;;
    --dry-run) dry_run=1 ;;
    --test-build) test_build=1 ;;
    *) echo "release: unknown option $arg (use --notarize, --dry-run, --test-build)" >&2; exit 2 ;;
  esac
done

problems=()
if [[ -z "${STELLWERK_SIGN_IDENTITY:-}" ]]; then
  echo "release: STELLWERK_SIGN_IDENTITY is required" >&2
  exit 2
fi
if (( notarize )) && [[ -z "${STELLWERK_NOTARY_PROFILE:-}" ]]; then
  echo "release: --notarize requires STELLWERK_NOTARY_PROFILE" >&2
  exit 2
fi
if [[ -n "$(git status --porcelain)" ]]; then
  problems+=("the working tree is dirty; commit or remove the changes first")
fi
if (( ! test_build )) && grep -q SOURCE_URL tools/third-party/header.md; then
  problems+=("tools/third-party/header.md still contains SOURCE_URL; set the source URL or pass --test-build")
fi
if (( ${#problems[@]} > 0 )); then
  for problem in "${problems[@]}"; do
    if (( dry_run )); then
      echo "release: a real run would refuse: $problem"
    else
      echo "release: refusing: $problem" >&2
    fi
  done
  (( dry_run )) || exit 1
fi

show() {
  local out="+" arg
  for arg in "$@"; do
    if [[ -n "${STELLWERK_NOTARY_PROFILE:-}" && "$arg" == "$STELLWERK_NOTARY_PROFILE" ]]; then
      out+=' "$STELLWERK_NOTARY_PROFILE"'
    else
      out+=" $(printf '%q' "$arg")"
    fi
  done
  echo "$out"
}

run() {
  show "$@"
  (( dry_run )) || "$@"
}

fail() {
  echo "release: $*" >&2
  exit 1
}

app="dist/Stellwerk.app"
is="is"
if (( dry_run )); then
  is="would be"
fi
helper="$app/Contents/Helpers/stellwerk-bridge"

run env STELLWERK_CONFIG=release STELLWERK_APP_DIR=dist STELLWERK_SIGN_IDENTITY="$STELLWERK_SIGN_IDENTITY" \
  tools/make-app.sh

# Signing is checked per file because make-app signs the helper and the app separately (no --deep).
for target in "$helper" "$app"; do
  run codesign --verify --strict --verbose=2 "$target"
  show codesign -dv "$target"
  echo "  (require runtime in the CodeDirectory flags and a Timestamp= line)"
  if (( ! dry_run )); then
    details="$(codesign -dv "$target" 2>&1)"
    echo "$details"
    grep -Eq '^CodeDirectory .*flags=0x[0-9a-f]+\([^)]*runtime' <<< "$details" \
      || fail "$target is not signed with the hardened runtime"
    grep -q '^Timestamp=' <<< "$details" || fail "$target has no secure timestamp"
  fi
  show codesign -d --entitlements - --xml "$target"
  echo "  (fail if com.apple.security.get-task-allow is present)"
  if (( ! dry_run )); then
    entitlements="$(codesign -d --entitlements - --xml "$target" 2>/dev/null)"
    if grep -q 'com.apple.security.get-task-allow' <<< "$entitlements"; then
      fail "$target carries com.apple.security.get-task-allow"
    fi
  fi
done

if (( dry_run )); then
  plist="Support/Info.plist"
  echo "release: dry run reads the version from $plist; a real run reads it from $app/Contents/Info.plist"
else
  plist="$app/Contents/Info.plist"
fi
version="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$plist")"
build="$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$plist")"
name="Stellwerk-$version-$build"
if (( test_build )); then
  name+="-test"
fi
record="dist/$name.txt"
stage="dist/$name"
zip="dist/$name.zip"

show git rev-parse HEAD
show git rev-parse 'HEAD^{tree}'
show sh tools/ci/github-snapshot.sh --tree
# The GitHub mirror carries this tree for the release tag; the test plan compares the two.
snapshot_tree="$(sh tools/ci/github-snapshot.sh --tree)" || fail "tools/ci/github-snapshot.sh --tree failed"
echo "release: snapshot tree $snapshot_tree"
echo "+ write commit, tree, snapshot tree, version and build to $record"
if (( ! dry_run )); then
  {
    echo "commit=$(git rev-parse HEAD)"
    echo "tree=$(git rev-parse 'HEAD^{tree}')"
    echo "snapshot_tree=$snapshot_tree"
    echo "version=$version"
    echo "build=$build"
  } > "$record"
fi

run rm -rf "$stage"
run mkdir -p "$stage"
run ditto "$app" "$stage/Stellwerk.app"
run cp "$app/Contents/Resources/LICENSE.md" "$stage/LICENSE.md"
run cp "$app/Contents/Resources/THIRD_PARTY_NOTICES.md" "$stage/THIRD_PARTY_NOTICES.md"
run rm -f "$zip"
run ditto -c -k --keepParent "$stage" "$zip"

if (( notarize )); then
  submit=(xcrun notarytool submit "$zip" --keychain-profile "$STELLWERK_NOTARY_PROFILE" --wait --output-format json)
  show "${submit[@]}"
  echo "  (require status Accepted)"
  if (( ! dry_run )); then
    result="$("${submit[@]}")" || true
    submission="$(plutil -extract id raw -o - - <<< "$result" 2>/dev/null || echo unknown)"
    status="$(plutil -extract status raw -o - - <<< "$result" 2>/dev/null || echo unknown)"
    if [[ "$status" != "Accepted" ]]; then
      echo "release: notarization status $status, submission id $submission" >&2
      echo "release: log: xcrun notarytool log $submission --keychain-profile \"\$STELLWERK_NOTARY_PROFILE\"" >&2
      exit 1
    fi
  fi
  run xcrun stapler staple "$stage/Stellwerk.app"
  echo "release: rebuilding $zip with the stapled app; the unstapled ZIP is overwritten"
  run rm -f "$zip"
  run ditto -c -k --keepParent "$stage" "$zip"
  run xcrun stapler validate "$stage/Stellwerk.app"
  show spctl -a -t exec -vv "$stage/Stellwerk.app"
  echo "  (require source=Notarized Developer ID)"
  if (( ! dry_run )); then
    assessment="$(spctl -a -t exec -vv "$stage/Stellwerk.app" 2>&1)" || fail "spctl rejected the app: $assessment"
    echo "$assessment"
    grep -q 'source=Notarized Developer ID' <<< "$assessment" || fail "the app is not assessed as Notarized Developer ID"
  fi
  echo "release: $zip $is signed and notarized"
else
  echo "release: $zip $is signed but NOT notarized"
fi
if (( test_build )); then
  echo "release: TEST BUILD ($zip): not a release candidate; do not publish it"
fi
if (( dry_run )); then
  echo "release: dry run, no command was run"
fi
