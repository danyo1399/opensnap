#!/usr/bin/env bash
# CI helper: imports a Developer ID Application certificate (.p12, base64-encoded) into a temporary
# keychain and prints the signing identity to $GITHUB_OUTPUT as `identity`.
#
# Environment: MACOS_CERTIFICATE_P12_BASE64, MACOS_CERTIFICATE_PASSWORD, RUNNER_TEMP
# Remove the keychain afterwards with: security delete-keychain "$RUNNER_TEMP/opensnap-signing.keychain-db"
set -euo pipefail

: "${MACOS_CERTIFICATE_P12_BASE64:?}" "${MACOS_CERTIFICATE_PASSWORD:?}"
temp="${RUNNER_TEMP:-$(mktemp -d)}"
keychain="$temp/opensnap-signing.keychain-db"
keychain_password="$(uuidgen)"
certificate="$temp/opensnap-certificate.p12"

security create-keychain -p "$keychain_password" "$keychain"
security set-keychain-settings -lut 21600 "$keychain"
security unlock-keychain -p "$keychain_password" "$keychain"

printf '%s' "$MACOS_CERTIFICATE_P12_BASE64" | base64 --decode > "$certificate"
security import "$certificate" -k "$keychain" -P "$MACOS_CERTIFICATE_PASSWORD" -f pkcs12 \
  -T /usr/bin/codesign -T /usr/bin/security
rm -f "$certificate"

# Allow codesign to use the key without a UI prompt.
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$keychain_password" "$keychain" >/dev/null
# Put the temporary keychain first in the search list.
# shellcheck disable=SC2046
security list-keychains -d user -s "$keychain" $(security list-keychains -d user | tr -d '"')

identity="$(security find-identity -v -p codesigning "$keychain" \
  | sed -n 's/.*"\(Developer ID Application:.*\)"/\1/p' | head -1)"
[[ -n "$identity" ]] || { echo "error: no 'Developer ID Application' identity in the certificate" >&2; exit 1; }

echo "Using signing identity: $identity"
[[ -n "${GITHUB_OUTPUT:-}" ]] && echo "identity=$identity" >> "$GITHUB_OUTPUT"
