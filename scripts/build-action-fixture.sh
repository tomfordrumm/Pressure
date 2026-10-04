#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
stage=$(mktemp -d "${TMPDIR:-/tmp}/pressure-action-fixture.XXXXXX")
app="$stage/PressureActionFixture.app"
mkdir -p "$app/Contents/MacOS"
swiftc -module-cache-path "$PWD/.build/ModuleCache" Tests/Fixtures/ActionFixture.swift -o "$app/Contents/MacOS/PressureActionFixture"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>CFBundleExecutable</key><string>PressureActionFixture</string><key>CFBundleIdentifier</key><string>local.pressure.action-fixture</string><key>CFBundleName</key><string>Pressure Action Fixture</string><key>CFBundlePackageType</key><string>APPL</string><key>NSPrincipalClass</key><string>NSApplication</string></dict></plist>
PLIST
codesign --force --sign - "$app"
printf '%s\n' "$app" > build/action-fixture-path.txt
printf '%s\n' "$app"
