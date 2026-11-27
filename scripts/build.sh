#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
xcodebuild -project Pressure.xcodeproj -scheme Pressure -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath build/DerivedData \
  -clonedSourcePackagesDirPath build/SourcePackages -disableAutomaticPackageResolution \
  CODE_SIGNING_ALLOWED=NO build > build/build.log 2>&1 || {
  tail -60 build/build.log; exit 1;
}
# File Provider may immediately restore FinderInfo in Documents. Sign outside it.
stage=$(mktemp -d "${TMPDIR:-/tmp}/pressure-build.XXXXXX")
app="$stage/Pressure.app"
ditto --norsrc build/DerivedData/Build/Products/Release/Pressure.app "$app"
xattr -cr "$app"
cp LICENSE "$app/Contents/Resources/LICENSE"
cp build/SourcePackages/checkouts/Sparkle/LICENSE "$app/Contents/Resources/Sparkle-LICENSE"
scripts/verify-sparkle-app.sh "$app"
if [[ -n "${SIGN_IDENTITY:-}" ]]; then
  sign_options=(--force --options runtime --timestamp --sign "$SIGN_IDENTITY")
  if [[ -n "${SIGN_KEYCHAIN:-}" ]]; then
    sign_options+=(--keychain "$SIGN_KEYCHAIN")
  fi
else
  sign_options=(--force --sign -)
fi
# Sign Apple's nested-code layout from the inside out, retaining downloader entitlements.
framework="$app/Contents/Frameworks/Sparkle.framework"
sparkle_version="$framework/Versions/B"
codesign "${sign_options[@]}" "$sparkle_version/XPCServices/Installer.xpc"
codesign "${sign_options[@]}" --preserve-metadata=entitlements "$sparkle_version/XPCServices/Downloader.xpc"
codesign "${sign_options[@]}" "$sparkle_version/Autoupdate"
codesign "${sign_options[@]}" "$sparkle_version/Updater.app"
codesign "${sign_options[@]}" "$framework"
codesign "${sign_options[@]}" "$app"
codesign --verify --deep --strict "$app"
printf '%s\n' "$app" > build/artifact-path.txt
lipo -archs "$app/Contents/MacOS/Pressure"
printf '%s\n' "$app"
