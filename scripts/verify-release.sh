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
"$(dirname "$0")/verify-signed-app.sh" "$app"
version=$(plutil -extract CFBundleShortVersionString raw -o - "$app/Contents/Info.plist")
[[ "$dmg_file" == "Pressure-$version.dmg" ]]
