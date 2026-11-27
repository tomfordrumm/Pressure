#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

: "${RUNNER_TEMP:?The hosted runner must provide RUNNER_TEMP}"
: "${DEVELOPER_ID_P12_BASE64:?Missing release secret DEVELOPER_ID_P12_BASE64}"
: "${DEVELOPER_ID_P12_PASSWORD:?Missing release secret DEVELOPER_ID_P12_PASSWORD}"
: "${NOTARY_KEY_P8_BASE64:?Missing release secret NOTARY_KEY_P8_BASE64}"
: "${NOTARY_KEY_ID:?Missing release secret NOTARY_KEY_ID}"
: "${NOTARY_ISSUER_ID:?Missing release secret NOTARY_ISSUER_ID}"

umask 077
credential_dir=$(mktemp -d "$RUNNER_TEMP/pressure-signing.XXXXXX")
export SIGN_KEYCHAIN="$credential_dir/pressure.keychain-db"
export NOTARY_KEY_PATH="$credential_dir/auth-key.p8"
certificate_path="$credential_dir/developer-id.p12"
original_keychains=()
while IFS= read -r keychain; do
  keychain="${keychain#"${keychain%%[![:space:]]*}"}"
  keychain="${keychain#\"}"
  keychain="${keychain%\"}"
  [[ -z "$keychain" ]] || original_keychains+=("$keychain")
done < <(security list-keychains -d user)

cleanup() {
  if [[ ${#original_keychains[@]} -gt 0 ]]; then
    security list-keychains -d user -s "${original_keychains[@]}" >/dev/null 2>&1 || true
  fi
  security delete-keychain "$SIGN_KEYCHAIN" >/dev/null 2>&1 || true
  rm -rf "$credential_dir"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

printf '%s' "$DEVELOPER_ID_P12_BASE64" | /usr/bin/base64 -D > "$certificate_path"
printf '%s' "$NOTARY_KEY_P8_BASE64" | /usr/bin/base64 -D > "$NOTARY_KEY_PATH"
keychain_password=$(openssl rand -hex 32)
security create-keychain -p "$keychain_password" "$SIGN_KEYCHAIN"
security set-keychain-settings -lut 5400 "$SIGN_KEYCHAIN"
security unlock-keychain -p "$keychain_password" "$SIGN_KEYCHAIN"
if [[ ${#original_keychains[@]} -gt 0 ]]; then
  security list-keychains -d user -s "$SIGN_KEYCHAIN" "${original_keychains[@]}"
else
  security list-keychains -d user -s "$SIGN_KEYCHAIN"
fi
security import "$certificate_path" -k "$SIGN_KEYCHAIN" -P "$DEVELOPER_ID_P12_PASSWORD" \
  -T /usr/bin/codesign >/dev/null
security set-key-partition-list -S apple-tool:,apple:,codesign: -s \
  -k "$keychain_password" "$SIGN_KEYCHAIN" >/dev/null
rm -f "$certificate_path"
unset DEVELOPER_ID_P12_BASE64 DEVELOPER_ID_P12_PASSWORD NOTARY_KEY_P8_BASE64 keychain_password

SIGN_IDENTITY=$(security find-identity -v -p codesigning "$SIGN_KEYCHAIN" | awk '
  /"Developer ID Application:/ { fingerprint = $2; count++ }
  END { if (count == 1) print fingerprint; else exit 1 }
') || { echo 'Exactly one Developer ID Application identity is required.' >&2; exit 1; }
export SIGN_IDENTITY

scripts/build.sh
scripts/notarize.sh
app=$(cat build/artifact-path.txt)
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")
scripts/verify-release.sh "build/Pressure-$version.dmg"
scripts/package-update.sh "$app"
