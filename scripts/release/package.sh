#!/usr/bin/env bash
# Builds a universal Release OpenSnap.app, code-signs it, packages a DMG and, if credentials are
# configured, notarizes and staples it. Used by .github/workflows/release.yml and `make release`.
#
# Usage: scripts/release/package.sh [VERSION] [BUILD_NUMBER]
#   VERSION       e.g. 1.2.0 or 1.2.0-beta.1 (default: MARKETING_VERSION from project.yml)
#   BUILD_NUMBER  integer CFBundleVersion (default: 1)
#
# Environment:
#   SIGNING_IDENTITY      codesign identity, e.g. "Developer ID Application: Jane Doe (ABCDE12345)".
#                         Default "-" (ad-hoc): runs locally, but Gatekeeper blocks it on other Macs.
#   REQUIRE_NOTARIZATION  default "false"; when "true" or "1", fail if SIGNING_IDENTITY is ad-hoc/unset
#                         or no notarization credentials are configured.
#   OUTPUT_DIR            default build/release
#   Notarization (optional, needs a Developer ID identity) — one of:
#     NOTARY_KEYCHAIN_PROFILE                              profile from `xcrun notarytool store-credentials`
#     NOTARY_API_KEY_PATH + NOTARY_API_KEY_ID + NOTARY_API_ISSUER_ID   App Store Connect API key
#     NOTARY_APPLE_ID + NOTARY_PASSWORD + NOTARY_TEAM_ID   Apple ID with an app-specific password
set -euo pipefail

log()  { printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }
warn() { printf '\033[1;33mwarning:\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31merror:\033[0m %s\n' "$*" >&2; exit 1; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"

VERSION="${1:-$(sed -n 's/^ *MARKETING_VERSION: *//p' project.yml | head -1)}"
BUILD_NUMBER="${2:-1}"
SHORT_VERSION="${VERSION%%-*}" # CFBundleShortVersionString must be numeric: 1.2.0-beta.1 -> 1.2.0
[[ "$SHORT_VERSION" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]] || die "version '$VERSION' must look like 1.2.0 or 1.2.0-beta.1"
[[ "$BUILD_NUMBER" =~ ^[0-9]+$ ]] || die "build number '$BUILD_NUMBER' must be an integer"

SIGNING_IDENTITY="${SIGNING_IDENTITY:--}"
REQUIRE_NOTARIZATION="${REQUIRE_NOTARIZATION:-false}"
OUT="${OUTPUT_DIR:-$ROOT/build/release}"
ARCHIVE="$OUT/OpenSnap.xcarchive"
APP="$OUT/OpenSnap.app"
DMG="$OUT/OpenSnap-$VERSION.dmg"
ENTITLEMENTS="$ROOT/App/Resources/OpenSnap.entitlements"

notary_args=()
if [[ -n "${NOTARY_KEYCHAIN_PROFILE:-}" ]]; then
  notary_args=(--keychain-profile "$NOTARY_KEYCHAIN_PROFILE")
elif [[ -n "${NOTARY_API_KEY_PATH:-}" ]]; then
  notary_args=(--key "$NOTARY_API_KEY_PATH" --key-id "${NOTARY_API_KEY_ID:?}" --issuer "${NOTARY_API_ISSUER_ID:?}")
elif [[ -n "${NOTARY_APPLE_ID:-}" ]]; then
  notary_args=(--apple-id "$NOTARY_APPLE_ID" --password "${NOTARY_PASSWORD:?}" --team-id "${NOTARY_TEAM_ID:?}")
fi
if [[ ${#notary_args[@]} -gt 0 && "$SIGNING_IDENTITY" == "-" ]]; then
  die "notarization credentials are set but SIGNING_IDENTITY is ad-hoc; notarization needs a Developer ID Application identity"
fi
if [[ "$REQUIRE_NOTARIZATION" == "true" || "$REQUIRE_NOTARIZATION" == "1" ]]; then
  [[ "$SIGNING_IDENTITY" != "-" ]] || die "REQUIRE_NOTARIZATION is set but SIGNING_IDENTITY is missing or ad-hoc"
  [[ ${#notary_args[@]} -gt 0 ]] || die "REQUIRE_NOTARIZATION is set but no notarization credentials are configured"
fi

command -v xcodegen >/dev/null || die "xcodegen not found (brew install xcodegen)"
rm -rf "$OUT"
mkdir -p "$OUT"

log "Building OpenSnap $VERSION ($BUILD_NUMBER)"
xcodegen generate --quiet
# Signing is done below with codesign rather than by Xcode, so the same path works for ad-hoc,
# local Developer ID and CI builds without Xcode account/provisioning setup.
xcodebuild archive \
  -project OpenSnap.xcodeproj \
  -scheme OpenSnap \
  -configuration Release \
  -destination 'generic/platform=macOS' \
  -archivePath "$ARCHIVE" \
  MARKETING_VERSION="$SHORT_VERSION" \
  CURRENT_PROJECT_VERSION="$BUILD_NUMBER" \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  -quiet
ditto "$ARCHIVE/Products/Applications/OpenSnap.app" "$APP"
lipo -info "$APP/Contents/MacOS/OpenSnap"

log "Signing with identity: $SIGNING_IDENTITY"
sign_flags=(--force --options runtime --sign "$SIGNING_IDENTITY")
[[ "$SIGNING_IDENTITY" != "-" ]] && sign_flags+=(--timestamp)
# Nested code must be signed before the bundle that contains it.
while IFS= read -r -d '' nested; do
  codesign "${sign_flags[@]}" "$nested"
done < <(find "$APP/Contents" \( -name '*.framework' -o -name '*.dylib' -o -name '*.xpc' -o -name '*.appex' \) -prune -print0)
codesign "${sign_flags[@]}" --entitlements "$ENTITLEMENTS" "$APP"
codesign --verify --strict --verbose=2 "$APP"
codesign --display --entitlements - "$APP" >/dev/null

log "Creating $(basename "$DMG")"
staging="$OUT/dmg"
mkdir -p "$staging"
ditto "$APP" "$staging/OpenSnap.app"
ln -s /Applications "$staging/Applications"
# hdiutil occasionally fails with "Resource busy" on CI runners; retry a few times.
for attempt in 1 2 3 4; do
  if hdiutil create -volname "OpenSnap $VERSION" -srcfolder "$staging" -fs HFS+ -format UDZO -ov "$DMG" -quiet; then
    break
  fi
  [[ $attempt -eq 4 ]] && die "hdiutil create failed"
  warn "hdiutil create failed (attempt $attempt), retrying"
  sleep $((attempt * 5))
done
rm -rf "$staging"
[[ "$SIGNING_IDENTITY" != "-" ]] && codesign --force --timestamp --sign "$SIGNING_IDENTITY" "$DMG"

if [[ ${#notary_args[@]} -gt 0 ]]; then
  log "Notarizing (this usually takes a few minutes)"
  result="$OUT/notarization.json"
  xcrun notarytool submit "$DMG" "${notary_args[@]}" --wait --timeout 30m --output-format json | tee "$result"
  status="$(plutil -extract status raw -o - "$result" 2>/dev/null || echo unknown)"
  if [[ "$status" != "Accepted" ]]; then
    submission_id="$(plutil -extract id raw -o - "$result" 2>/dev/null || true)"
    [[ -n "$submission_id" ]] && xcrun notarytool log "$submission_id" "${notary_args[@]}" || true
    die "notarization finished with status: $status"
  fi
  xcrun stapler staple "$DMG"
  xcrun stapler validate "$DMG"
  spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG"
  NOTARIZED=true
else
  warn "notarization skipped (no credentials). Gatekeeper will block this build on other Macs."
  NOTARIZED=false
fi

(cd "$OUT" && shasum -a 256 "$(basename "$DMG")" > "$(basename "$DMG").sha256")

if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
  {
    echo "dmg=$DMG"
    echo "checksum=$DMG.sha256"
    echo "notarized=$NOTARIZED"
  } >> "$GITHUB_OUTPUT"
fi

log "Done"
ls -lh "$OUT"/*.dmg "$OUT"/*.sha256
