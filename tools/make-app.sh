#!/usr/bin/env bash
# Builds Stellwerk.app. Env: STELLWERK_CONFIG (release|debug), STELLWERK_APP_DIR (default dist), VERIFY_JOBS,
# STELLWERK_SIGN_IDENTITY (Developer ID signing with hardened runtime; ad hoc when unset).
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

config="${STELLWERK_CONFIG:-release}"
app_dir="${STELLWERK_APP_DIR:-dist}"
if [[ -n "${VERIFY_JOBS:-}" ]]; then
  jobs="$VERIFY_JOBS"
else
  jobs=$(( $(sysctl -n hw.ncpu) * 8 / 10 ))
fi
if (( jobs < 1 )); then
  jobs=1
fi

# The plist is embedded at link time, but SwiftPM does not relink when only the plist changes.
built_app="$(swift build -c "$config" --show-bin-path)/Stellwerk"
if [[ -f "$built_app" && Support/Info.plist -nt "$built_app" ]]; then
  rm -f "$built_app"
fi

swift build -c "$config" -j "$jobs" --product Stellwerk
swift build -c "$config" -j "$jobs" --product stellwerk-bridge
bin_dir="$(swift build -c "$config" --show-bin-path)"

write_notices() {
  local out="$1" resolved="Package.resolved" classes="tools/third-party/packages.txt"
  local count i identity location version status checkout license found listed=" "
  cat tools/third-party/header.md > "$out"
  count="$(plutil -extract pins raw -o - "$resolved")"
  for (( i = 0; i < count; i++ )); do
    identity="$(plutil -extract "pins.$i.identity" raw -o - "$resolved")"
    listed+="$identity "
    status="$(awk -v id="$identity" '$1 == id { print $2 }' "$classes")"
    case "$status" in
      linked) ;;
      unlinked) continue ;;
      *) echo "make-app: $identity from $resolved is not classified in $classes" >&2; return 1 ;;
    esac
    location="$(plutil -extract "pins.$i.location" raw -o - "$resolved")"
    version="$(plutil -extract "pins.$i.state.version" raw -o - "$resolved" 2>/dev/null \
      || plutil -extract "pins.$i.state.revision" raw -o - "$resolved")"
    checkout=".build/checkouts/$(basename "$location" .git)"
    found=0
    printf '\n---\n\n## %s %s\n\n%s\n' "$(basename "$location" .git)" "$version" "$location" >> "$out"
    for license in "$checkout"/LICENSE* "$checkout"/NOTICE*; do
      [[ -f "$license" ]] || continue
      [[ "$(basename "$license")" == LICENSE* ]] && found=1
      printf '\n### %s\n\n```\n' "$(basename "$license")" >> "$out"
      cat "$license" >> "$out"
      printf '\n```\n' >> "$out"
    done
    if (( found == 0 )); then
      echo "make-app: no license file for linked package $identity in $checkout" >&2
      return 1
    fi
  done
  while read -r identity status _; do
    [[ -z "$identity" || "$identity" == \#* ]] && continue
    if [[ "$listed" != *" $identity "* ]]; then
      echo "make-app: $classes lists $identity, which is not in $resolved" >&2
      return 1
    fi
  done < "$classes"
}

app="$app_dir/Stellwerk.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Helpers" "$app/Contents/Resources"

cp "$bin_dir/Stellwerk" "$app/Contents/MacOS/Stellwerk"
cp "$bin_dir/stellwerk-bridge" "$app/Contents/Helpers/stellwerk-bridge"
for lproj in Support/*.lproj; do
  cp -R "$lproj" "$app/Contents/Resources/"
done

icns=".build/icon/AppIcon.icns"
if [[ ! -f "$icns" || tools/icon/icon.svg -nt "$icns" || tools/icon/render-iconset.swift -nt "$icns" ]]; then
  rm -rf .build/icon/AppIcon.iconset
  mkdir -p .build/icon
  swift tools/icon/render-iconset.swift tools/icon/icon.svg .build/icon/AppIcon.iconset
  iconutil -c icns -o "$icns" .build/icon/AppIcon.iconset
fi
cp "$icns" "$app/Contents/Resources/AppIcon.icns"
cp LICENSE.md "$app/Contents/Resources/LICENSE.md"
write_notices "$app/Contents/Resources/THIRD_PARTY_NOTICES.md"

plist="$app/Contents/Info.plist"
cp Support/Info.plist "$plist"
/usr/libexec/PlistBuddy -c "Add :CFBundleExecutable string Stellwerk" "$plist"
/usr/libexec/PlistBuddy -c "Add :CFBundlePackageType string APPL" "$plist"
/usr/libexec/PlistBuddy -c "Add :NSHighResolutionCapable bool true" "$plist"
/usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string AppIcon" "$plist"

if [[ -n "${STELLWERK_SIGN_IDENTITY:-}" ]]; then
  sign=(codesign --force --options runtime --timestamp --sign "$STELLWERK_SIGN_IDENTITY")
else
  sign=(codesign --force --sign -)
fi
"${sign[@]}" "$app/Contents/Helpers/stellwerk-bridge"
"${sign[@]}" "$app"

echo "$app"
