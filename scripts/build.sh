#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
xcodebuild -project Pressure.xcodeproj -scheme Pressure -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath build/DerivedData \
  CODE_SIGNING_ALLOWED=NO build > build/build.log 2>&1 || {
  tail -60 build/build.log; exit 1;
}
# File Provider may immediately restore FinderInfo in Documents. Sign outside it.
stage=$(mktemp -d "${TMPDIR:-/tmp}/pressure-build.XXXXXX")
app="$stage/Pressure.app"
ditto --norsrc build/DerivedData/Build/Products/Release/Pressure.app "$app"
xattr -cr "$app"
cp LICENSE "$app/Contents/Resources/LICENSE"
if [[ -n "${SIGN_IDENTITY:-}" ]]; then
  sign_options=(--force --options runtime --timestamp --sign "$SIGN_IDENTITY")
  if [[ -n "${SIGN_KEYCHAIN:-}" ]]; then
    sign_options+=(--keychain "$SIGN_KEYCHAIN")
  fi
  codesign "${sign_options[@]}" "$app"
else
  codesign --force --sign - "$app"
fi
codesign --verify --strict "$app"
architectures=$(lipo -archs "$app/Contents/MacOS/Pressure" | tr ' ' '\n' | LC_ALL=C sort | paste -sd ' ' -)
[[ "$architectures" == 'arm64 x86_64' ]]
printf '%s\n' "$app" > build/artifact-path.txt
printf '%s\n' "$architectures"
printf '%s\n' "$app"
