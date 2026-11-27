#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

app=$1
output=$2
plist="$app/Contents/Info.plist"
version=$(plutil -extract CFBundleShortVersionString raw -o - "$plist")
build=$(plutil -extract CFBundleVersion raw -o - "$plist")
minimum_os=$(plutil -extract LSMinimumSystemVersion raw -o - "$plist")
public_key=$(plutil -extract SUPublicEDKey raw -o - "$plist")
archive="build/Pressure-$version.zip"
archive_url="https://github.com/tomfordrumm/Pressure/releases/download/v$version/"
generator="build/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_appcast"
[[ "$version" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]]
[[ "$build" =~ ^[1-9][0-9]*$ ]]
[[ -x "$generator" && -s "$archive" ]]

work_dir=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/pressure-appcast.XXXXXX")
trap 'rm -rf "$work_dir"' EXIT
cp "$archive" "$work_dir/"
options=(--download-url-prefix "$archive_url" --maximum-versions 1 --maximum-deltas 0)
if [[ -n "${SPARKLE_PRIVATE_KEY:-}" || "${GITHUB_ACTIONS:-}" == true ]]; then
  : "${SPARKLE_PRIVATE_KEY:?Missing protected release secret SPARKLE_PRIVATE_KEY}"
  printf '%s' "$SPARKLE_PRIVATE_KEY" | "$generator" --ed-key-file - "${options[@]}" -o "$output" "$work_dir"
  unset SPARKLE_PRIVATE_KEY
else
  "$generator" --account com.github.tomfordrumm.pressure "${options[@]}" -o "$output" "$work_dir"
fi

xmllint --noout "$output"
[[ $(xmllint --xpath 'count(/rss/channel/item)' "$output") == 1 ]]
[[ $(xmllint --xpath 'string(/rss/channel/item/enclosure/@url)' "$output") == "$archive_url${archive##*/}" ]]
[[ $(xmllint --xpath 'string(/rss/channel/item/enclosure/@length)' "$output") == "$(stat -f '%z' "$archive")" ]]
[[ $(xmllint --xpath 'string(/rss/channel/item/*[local-name()="version"])' "$output") == "$build" ]]
[[ $(xmllint --xpath 'string(/rss/channel/item/*[local-name()="shortVersionString"])' "$output") == "$version" ]]
[[ $(xmllint --xpath 'string(/rss/channel/item/*[local-name()="minimumSystemVersion"])' "$output") == "$minimum_os" ]]
signature=$(xmllint --xpath 'string(/rss/channel/item/enclosure/@*[local-name()="edSignature"])' "$output")
xcrun swift scripts/verify-update-signature.swift "$archive" "$public_key" "$signature"
echo "Appcast verified for Pressure $version (build $build)."
