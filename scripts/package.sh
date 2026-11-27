#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app=$(cat build/artifact-path.txt)
[[ -d "$app" ]] || { echo 'Run scripts/build.sh first.' >&2; exit 1; }
codesign --verify --strict "$app"
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")
output="build/Pressure-$version.dmg"
stage=$(mktemp -d "${TMPDIR:-/tmp}/pressure-dmg.XXXXXX")
trap 'rm -rf "$stage"' EXIT
ditto --norsrc "$app" "$stage/Pressure.app"
ln -s /Applications "$stage/Applications"
hdiutil create -volname "Pressure $version" -srcfolder "$stage" -format UDZO -ov "$output"
if [[ -n "${SIGN_IDENTITY:-}" ]]; then
  sign_options=(--force --timestamp --sign "$SIGN_IDENTITY")
  if [[ -n "${SIGN_KEYCHAIN:-}" ]]; then
    sign_options+=(--keychain "$SIGN_KEYCHAIN")
  fi
  codesign "${sign_options[@]}" "$output"
fi
(cd build && shasum -a 256 "${output##*/}" > "${output##*/}.sha256")
