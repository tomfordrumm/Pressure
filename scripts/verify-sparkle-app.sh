#!/bin/bash
set -euo pipefail

app=$1
plist="$app/Contents/Info.plist"
executable="$app/Contents/MacOS/Pressure"
sparkle="$app/Contents/Frameworks/Sparkle.framework/Versions/B"
[[ $(plutil -extract SUFeedURL raw -o - "$plist") == 'https://tomfordrumm.github.io/Pressure/appcast.xml' ]]
public_key=$(plutil -extract SUPublicEDKey raw -o - "$plist")
[[ $(printf '%s' "$public_key" | base64 -D | wc -c) -eq 32 ]]
[[ $(plutil -extract SUEnableAutomaticChecks raw -o - "$plist") == false ]]
[[ $(plutil -extract SUAutomaticallyUpdate raw -o - "$plist") == false ]]
for binary in "$executable" "$sparkle/Sparkle"; do
  architectures=$(lipo -archs "$binary" | tr ' ' '\n' | LC_ALL=C sort | paste -sd ' ' -)
  [[ "$architectures" == 'arm64 x86_64' ]]
done
for architecture in arm64 x86_64; do
  libraries=$(otool -arch "$architecture" -L "$executable")
  grep -Fq '@rpath/Sparkle.framework/Versions/B/Sparkle' <<< "$libraries"
  otool -arch "$architecture" -l "$executable" | awk '
    $1 == "cmd" { runpath = ($2 == "LC_RPATH") }
    runpath && $1 == "path" && $2 == "@executable_path/../Frameworks" { found = 1 }
    END { exit(found ? 0 : 1) }
  '
done
echo 'Sparkle linkage and upgrade settings verified for arm64 and x86_64.'
