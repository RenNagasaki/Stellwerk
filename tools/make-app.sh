#!/usr/bin/env bash
# Builds Stellwerk.app. Env: STELLWERK_CONFIG (release|debug), STELLWERK_APP_DIR (default dist), VERIFY_JOBS.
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

plist="$app/Contents/Info.plist"
cp Support/Info.plist "$plist"
/usr/libexec/PlistBuddy -c "Add :CFBundleExecutable string Stellwerk" "$plist"
/usr/libexec/PlistBuddy -c "Add :CFBundlePackageType string APPL" "$plist"
/usr/libexec/PlistBuddy -c "Add :NSHighResolutionCapable bool true" "$plist"
/usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string AppIcon" "$plist"

codesign --force --sign - "$app/Contents/Helpers/stellwerk-bridge"
codesign --force --sign - "$app"

echo "$app"
