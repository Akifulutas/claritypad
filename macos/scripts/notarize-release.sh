#!/usr/bin/env bash
set -euo pipefail

usage() {
    cat <<'EOF'
Usage: DEVELOPER_ID_APP="..." APPLE_NOTARY_PROFILE="..." VERSION_TAG="v1.x.y" ./scripts/notarize-release.sh

Required environment variables:
  DEVELOPER_ID_APP       Developer ID Application certificate identity
                         (e.g. "Developer ID Application: Studio Name (TEAMID)")
  APPLE_NOTARY_PROFILE   Keychain profile configured via `xcrun notarytool store-credentials`
  VERSION_TAG            Release version tag used in the DMG filename (e.g. "v1.2.0")

Optional environment variables:
  OUTPUT_DIR             Output directory for signed/notarized artifacts (default: ./dist)
  CONFIGURATION          Xcode build configuration (default: Release)
EOF
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
    usage
    exit 0
fi

missing=()
for var_name in DEVELOPER_ID_APP APPLE_NOTARY_PROFILE VERSION_TAG; do
    if [[ -z "${!var_name:-}" ]]; then
        missing+=("$var_name")
    fi
done

if (( ${#missing[@]} > 0 )); then
    echo "Error: missing required environment variable(s): ${missing[*]}" >&2
    echo "" >&2
    usage >&2
    exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
PROJECT_PATH="$REPO_ROOT/ClarityPad/ClarityPad.xcodeproj"
APP_ENTITLEMENTS="$REPO_ROOT/ClarityPad/ClarityPad/ClarityPad.entitlements"
QL_ENTITLEMENTS="$REPO_ROOT/ClarityPad/ClarityPadQuickLook/ClarityPadQuickLook.entitlements"

CONFIGURATION="${CONFIGURATION:-Release}"
OUTPUT_DIR="${OUTPUT_DIR:-$REPO_ROOT/dist}"
WORK_DIR="$REPO_ROOT/.build/notarize-release"
DERIVED_DATA_DIR="$WORK_DIR/DerivedData"
STAGING_DIR="$WORK_DIR/dmg-staging"

SAFE_VERSION="${VERSION_TAG//[^A-Za-z0-9._-]/}"
if [[ -z "$SAFE_VERSION" ]]; then
    echo "Error: VERSION_TAG sanitized to an empty string." >&2
    exit 1
fi

APP_NAME="ClarityPad.app"
DMG_PATH="$OUTPUT_DIR/ClarityPad-${SAFE_VERSION}.dmg"

cleanup() {
    rm -rf "$STAGING_DIR"
}
trap cleanup EXIT

mkdir -p "$OUTPUT_DIR" "$WORK_DIR"
rm -rf "$STAGING_DIR"
mkdir -p "$STAGING_DIR"

echo "==> Building $CONFIGURATION target (ClarityPad)..."
xcodebuild \
    -project "$PROJECT_PATH" \
    -scheme ClarityPad \
    -configuration "$CONFIGURATION" \
    -derivedDataPath "$DERIVED_DATA_DIR" \
    CODE_SIGNING_ALLOWED=NO \
    clean build

BUILT_APP="$DERIVED_DATA_DIR/Build/Products/$CONFIGURATION/ClarityPad.app"
if [[ ! -d "$BUILT_APP" ]]; then
    echo "Error: expected built bundle missing at $BUILT_APP" >&2
    exit 1
fi

APP_PATH="$STAGING_DIR/$APP_NAME"
ditto "$BUILT_APP" "$APP_PATH"

echo "==> Inside-out signing embedded frameworks & dylibs..."
if [[ -d "$APP_PATH/Contents/Frameworks" ]]; then
    while IFS= read -r -d '' bin_path; do
        codesign --force --options runtime --timestamp --sign "$DEVELOPER_ID_APP" "$bin_path"
    done < <(find "$APP_PATH/Contents/Frameworks" -type f \( -name "*.dylib" -o -perm -111 \) -print0)

    while IFS= read -r -d '' fw_path; do
        codesign --force --options runtime --timestamp --sign "$DEVELOPER_ID_APP" "$fw_path"
    done < <(find "$APP_PATH/Contents/Frameworks" -maxdepth 1 -type d -name "*.framework" -print0)
fi

QL_APPEX="$APP_PATH/Contents/PlugIns/ClarityPadQuickLook.appex"
if [[ -d "$QL_APPEX" ]]; then
    echo "==> Signing ClarityPadQuickLook.appex with hardened runtime & entitlements..."
    codesign --force --options runtime --timestamp \
        --entitlements "$QL_ENTITLEMENTS" \
        --sign "$DEVELOPER_ID_APP" \
        "$QL_APPEX"
fi

echo "==> Signing main bundle $APP_NAME with hardened runtime & entitlements..."
codesign --force --options runtime --timestamp \
    --entitlements "$APP_ENTITLEMENTS" \
    --sign "$DEVELOPER_ID_APP" \
    "$APP_PATH"

echo "==> Verifying strict bundle signature..."
codesign --verify --deep --strict --verbose=2 "$APP_PATH"

ln -s /Applications "$STAGING_DIR/Applications"

echo "==> Creating DMG at $DMG_PATH..."
rm -f "$DMG_PATH"
hdiutil create \
    -volname "ClarityPad $SAFE_VERSION" \
    -srcfolder "$STAGING_DIR" \
    -ov \
    -format UDZO \
    "$DMG_PATH"

echo "==> Signing DMG..."
codesign --force --timestamp --sign "$DEVELOPER_ID_APP" "$DMG_PATH"
hdiutil verify "$DMG_PATH"

echo "==> Submitting DMG for notarization (profile: $APPLE_NOTARY_PROFILE)..."
xcrun notarytool submit "$DMG_PATH" \
    --keychain-profile "$APPLE_NOTARY_PROFILE" \
    --wait

echo "==> Stapling & validating notarization ticket..."
xcrun stapler staple "$DMG_PATH"
xcrun stapler validate "$DMG_PATH"

echo "==> Running Gatekeeper assessments..."
spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG_PATH"
spctl --assess --type exec --verbose=2 "$APP_PATH"

echo "==> Release artifact ready:"
echo "    DMG: $DMG_PATH"
shasum -a 256 "$DMG_PATH"
