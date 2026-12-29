#!/bin/zsh
# GitHub-hosted macOS only. The build and tests have already finished.
emulate -LR zsh
set -euo pipefail
fail() { print -ru2 -- "::error::$1"; exit 1; }
[[ ${GITHUB_ACTIONS:-} == true && -d ${RUNNER_TEMP:-} && $# == 1 ]] || fail 'Run from the Release workflow.'
required=(MACOS_CERT_P12_BASE64 MACOS_CERT_PASSWORD ASC_KEY_P8_BASE64 ASC_KEY_ID ASC_ISSUER_ID)
missing=()
for name in $required; do
  [[ -n ${(P)name:-} ]] || missing+=("$name")
done
(( ! $#missing )) || fail "Missing release secrets: ${(j:, :)missing}. See docs/RELEASING.md for one-time setup."
[[ $ASC_KEY_ID =~ '^[A-Za-z0-9]{10,}$' && $ASC_ISSUER_ID =~ '^[a-fA-F0-9]{8}(-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}$' ]] ||
  fail 'Check the App Store Connect team key ID and issuer UUID.'

umask 077
dir=$(mktemp -d "$RUNNER_TEMP/devcommand.XXXXXXXX")
kc="$dir/signing.keychain-db"
restore() {
  security delete-keychain "$kc" >/dev/null 2>&1 || true
  rm -rf -- "$dir"
}
trap restore EXIT
trap 'exit 1' HUP INT TERM
decode() {
  print -rn -- "$1" | tr -d '[:space:]' | /usr/bin/base64 -D > "$2" 2>/dev/null &&
    [[ -s "$2" ]] || fail "Invalid base64 in $3."
}
decode "$MACOS_CERT_P12_BASE64" "$dir/cert.p12" MACOS_CERT_P12_BASE64
export ASC_KEY_PATH="$dir/AuthKey.p8"
decode "$ASC_KEY_P8_BASE64" "$ASC_KEY_PATH" ASC_KEY_P8_BASE64
unset MACOS_CERT_P12_BASE64 ASC_KEY_P8_BASE64
password=$(openssl rand -hex 32)
security create-keychain -p "$password" "$kc"
security set-keychain-settings -lut 7200 "$kc"
security unlock-keychain -p "$password" "$kc"
security import "$dir/cert.p12" -f pkcs12 -k "$kc" -P "$MACOS_CERT_PASSWORD" -T /usr/bin/codesign >/dev/null 2>&1 ||
  fail 'Certificate import failed. Verify the password and export the Developer ID Application certificate with its private key.'
unset MACOS_CERT_PASSWORD
rm -f -- "$dir/cert.p12"
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$password" "$kc" >/dev/null
unset password
security list-keychains -d user -s "$kc"
identity=$(security find-identity -v -p codesigning "$kc" | awk -F'"' '/"Developer ID Application: .* \(PZ3DBS52XD\)"/ {print $2}')
[[ -n "$identity" && "$identity" != *$'\n'* ]] ||
  fail 'Expected one valid Developer ID Application signing identity for the DevCommand team.'
xcrun notarytool history --key "$ASC_KEY_PATH" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID" >/dev/null 2>&1 ||
  fail 'Apple could not authorize notarization. Check team API key, issuer and service availability.'
umask 022
SIGN_IDENTITY="$identity" DEVCOMMAND_PREBUILT=1 zsh scripts/release.sh "$1" --no-publish
