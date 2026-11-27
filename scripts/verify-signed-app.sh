#!/bin/bash
set -euo pipefail

app=$1
plist="$app/Contents/Info.plist"
[[ $(plutil -extract CFBundleIdentifier raw -o - "$plist") == com.github.tomfordrumm.pressure ]]
[[ $(plutil -extract LSMinimumSystemVersion raw -o - "$plist") == 14.0 ]]
cmp "$app/Contents/Resources/LICENSE" "$(dirname "$0")/../LICENSE"
[[ -s "$app/Contents/Resources/Sparkle-LICENSE" ]]
"$(dirname "$0")/verify-sparkle-app.sh" "$app"
codesign --verify --deep --strict "$app"
signature=$(codesign -dv --verbose=4 "$app" 2>&1)
grep -q '^Authority=Developer ID Application:' <<< "$signature"
grep -Eq 'flags=.*\(.*runtime.*\)' <<< "$signature"
team=$(sed -n 's/^TeamIdentifier=//p' <<< "$signature")
[[ -n "$team" ]]
framework="$app/Contents/Frameworks/Sparkle.framework"
for child in "$framework" "$framework/Versions/B/Autoupdate" "$framework/Versions/B/Updater.app" "$framework/Versions/B/XPCServices/"*.xpc; do
  child_signature=$(codesign -dv --verbose=4 "$child" 2>&1)
  grep -Fxq "TeamIdentifier=$team" <<< "$child_signature"
  grep -Eq 'flags=.*\(.*runtime.*\)' <<< "$child_signature"
done
xcrun stapler validate "$app"
spctl --assess --type execute --verbose=2 "$app"
