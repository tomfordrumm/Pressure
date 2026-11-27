#!/bin/bash
set -euo pipefail

dmg=$1
dmg_dir=$(cd "$(dirname "$dmg")" && pwd)
dmg_file=${dmg##*/}
dmg="$dmg_dir/$dmg_file"
(cd "$dmg_dir" && shasum -a 256 -c "$dmg_file.sha256")
codesign --verify --strict "$dmg"
xcrun stapler validate "$dmg"
spctl --assess --type open --context context:primary-signature --verbose=2 "$dmg"

mount_dir=$(mktemp -d "${TMPDIR:-/tmp}/pressure-release.XXXXXX")
attached=false
cleanup() {
  if "$attached"; then
    hdiutil detach "$mount_dir" >/dev/null
  fi
  rmdir "$mount_dir"
}
trap cleanup EXIT
hdiutil attach "$dmg" -mountpoint "$mount_dir" -nobrowse -readonly >/dev/null
attached=true
app="$mount_dir/Pressure.app"
codesign --verify --deep --strict "$app"
signature=$(codesign -dv --verbose=4 "$app" 2>&1)
grep -q '^Authority=Developer ID Application:' <<< "$signature"
grep -Eq 'flags=.*\(.*runtime.*\)' <<< "$signature"
xcrun stapler validate "$app"
spctl --assess --type execute --verbose=2 "$app"
architectures=$(lipo -archs "$app/Contents/MacOS/Pressure" | tr ' ' '\n' | LC_ALL=C sort | paste -sd ' ' -)
[[ "$architectures" == 'arm64 x86_64' ]]
plist="$app/Contents/Info.plist"
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$plist")
[[ "$dmg_file" == "Pressure-$version.dmg" ]]
[[ $(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$plist") == com.github.tomfordrumm.pressure ]]
[[ $(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$plist") == 14.0 ]]
cmp "$app/Contents/Resources/LICENSE" "$(dirname "$0")/../LICENSE"
