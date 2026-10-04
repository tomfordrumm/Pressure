#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
xcodebuild -project Pressure.xcodeproj -scheme Pressure -configuration Release \
  -derivedDataPath build/DerivedData CODE_SIGNING_ALLOWED=NO build > build/build.log 2>&1 || {
  tail -60 build/build.log; exit 1;
}
# File Provider may immediately restore FinderInfo in Documents. Sign outside it.
stage=$(mktemp -d "${TMPDIR:-/tmp}/pressure-build.XXXXXX")
app="$stage/Pressure.app"
ditto --norsrc build/DerivedData/Build/Products/Release/Pressure.app "$app"
xattr -cr "$app"
if [[ -n "${SIGN_IDENTITY:-}" ]]; then
  codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$app"
else
  codesign --force --sign - "$app"
fi
codesign --verify --strict "$app"
printf '%s\n' "$app" > build/artifact-path.txt
lipo -archs "$app/Contents/MacOS/Pressure"
printf '%s\n' "$app"
