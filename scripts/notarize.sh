#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
: "${SIGN_IDENTITY:?Set the Developer ID identity used by scripts/build.sh}"
if [[ -n "${NOTARY_KEY_PATH:-}" ]]; then
  : "${NOTARY_KEY_ID:?Set the App Store Connect API key ID}"
  : "${NOTARY_ISSUER_ID:?Set the App Store Connect API issuer ID}"
  notary_auth=(--key "$NOTARY_KEY_PATH" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER_ID")
else
  : "${NOTARY_PROFILE:?Set the existing notarytool Keychain profile label}"
  notary_auth=(--keychain-profile "$NOTARY_PROFILE")
fi
app=$(cat build/artifact-path.txt)
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")
output="build/Pressure-$version.dmg"
codesign --verify --strict "$app"
signature=$(codesign -dvv "$app" 2>&1)
[[ "$signature" == *"Authority=Developer ID Application:"* ]] || { echo 'Developer ID signature required.' >&2; exit 1; }
ditto -c -k --keepParent "$app" "build/Pressure-$version-notary.zip"
xcrun notarytool submit "build/Pressure-$version-notary.zip" "${notary_auth[@]}" --wait --timeout 20m --output-format json > "build/notary-app-$version.json"
python3 -c 'import json,sys; assert json.load(open(sys.argv[1]))["status"] == "Accepted"' "build/notary-app-$version.json"
xcrun stapler staple "$app"
xcrun stapler validate "$app"
scripts/package.sh
xcrun notarytool submit "$output" "${notary_auth[@]}" --wait --timeout 20m --output-format json > "build/notary-dmg-$version.json"
python3 -c 'import json,sys; assert json.load(open(sys.argv[1]))["status"] == "Accepted"' "build/notary-dmg-$version.json"
xcrun stapler staple "$output"
xcrun stapler validate "$output"
(cd build && shasum -a 256 "${output##*/}" > "${output##*/}.sha256")
