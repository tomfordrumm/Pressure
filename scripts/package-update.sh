#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

app=$1
version=$(plutil -extract CFBundleShortVersionString raw -o - "$app/Contents/Info.plist")
archive="build/Pressure-$version.zip"
work_dir=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/pressure-update.XXXXXX")
trap 'rm -rf "$work_dir"' EXIT

ditto -c -k --sequesterRsrc --keepParent "$app" "$work_dir/update.zip"
ditto -x -k "$work_dir/update.zip" "$work_dir/extracted"
scripts/verify-signed-app.sh "$work_dir/extracted/Pressure.app"
mv "$work_dir/update.zip" "$archive"
(cd build && shasum -a 256 "${archive##*/}" > "${archive##*/}.sha256")
