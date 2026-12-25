#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

VERSION="${1:-$(awk -F'"' '/MARKETING_VERSION:/ {print $2; exit}' project.yml)}"
if [[ -z "${VERSION:-}" ]]; then
    echo "Could not determine version from argument or project.yml" >&2
    exit 1
fi

DERIVED_DATA="$ROOT_DIR/build.noindex/release-universal"
DIST_DIR="$ROOT_DIR/dist"
STAGE_DIR="$ROOT_DIR/build.noindex/dmg-stage"
NOTARY_ZIP="$ROOT_DIR/build.noindex/ScrCtl-${VERSION}-notary.zip"
DMG_NAME="ScrCtl-${VERSION}-macOS-universal.dmg"
DMG_PATH="$DIST_DIR/$DMG_NAME"
CHECKSUM_PATH="$DIST_DIR/SHA256SUMS.txt"

# Prefer Developer ID Application for public releases, then Apple Development, then ad-hoc "-"
if [[ -z "${SIGN_ID:-}" ]]; then
    SIGN_ID="$(security find-identity -v -p codesigning | awk '/Developer ID Application:/ {print $2; exit}')"
fi
if [[ -z "${SIGN_ID:-}" ]]; then
    SIGN_ID="$(security find-identity -v -p codesigning | awk '/Apple Development:/ {print $2; exit}')"
fi
if [[ -z "${SIGN_ID:-}" ]]; then
    SIGN_ID="-"
fi

IS_DEVELOPER_ID=0
if [[ "$SIGN_ID" != "-" ]]; then
    SIGN_DESC="$(security find-identity -v -p codesigning | grep "$SIGN_ID" | head -n 1 || true)"
    echo "Using signing identity: $SIGN_DESC"
    if [[ "$SIGN_DESC" == *"Developer ID Application:"* ]]; then
        IS_DEVELOPER_ID=1
    fi
else
    echo "Warning: No Apple signing identity found in keychain; falling back to ad-hoc signature (-)." >&2
fi

# Resolve optional Apple notarization credentials from env vars or ~/.appstoreconnect/config.json
NOTARY_CONFIG_JSON="${NOTARY_CONFIG_JSON:-$HOME/.appstoreconnect/config.json}"
if [[ "${SKIP_NOTARIZATION:-0}" != "1" && -z "${NOTARY_KEY_PATH:-}" && -f "$NOTARY_CONFIG_JSON" ]]; then
    NOTARY_KEY_PATH="$(/usr/bin/python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d.get("key_path",""))' "$NOTARY_CONFIG_JSON" 2>/dev/null || true)"
    NOTARY_KEY_ID="${NOTARY_KEY_ID:-$(/usr/bin/python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d.get("key_id",""))' "$NOTARY_CONFIG_JSON" 2>/dev/null || true)}"
    NOTARY_ISSUER="${NOTARY_ISSUER:-$(/usr/bin/python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d.get("issuer_id",""))' "$NOTARY_CONFIG_JSON" 2>/dev/null || true)}"
fi

CAN_NOTARIZE=0
if [[ "$IS_DEVELOPER_ID" -eq 1 && "${SKIP_NOTARIZATION:-0}" != "1" && -n "${NOTARY_KEY_PATH:-}" && -f "${NOTARY_KEY_PATH:-}" && -n "${NOTARY_KEY_ID:-}" && -n "${NOTARY_ISSUER:-}" ]]; then
    CAN_NOTARIZE=1
fi

rm -rf "$DERIVED_DATA" "$STAGE_DIR" "$NOTARY_ZIP"
mkdir -p "$DIST_DIR" "$STAGE_DIR"

echo "Building Universal (arm64 + x86_64) Release for ScrCtl v${VERSION}..."
xcodebuild \
    -project ScrCtl.xcodeproj \
    -scheme ScrCtl \
    -configuration Release \
    -derivedDataPath "$DERIVED_DATA" \
    ARCHS="arm64 x86_64" \
    ONLY_ACTIVE_ARCH=NO \
    CODE_SIGN_IDENTITY="-" \
    build

APP_PATH="$DERIVED_DATA/Build/Products/Release/ScrCtl.app"
if [[ ! -d "$APP_PATH" ]]; then
    echo "Built app not found at $APP_PATH" >&2
    exit 1
fi

echo "Verifying universal architectures..."
ARCH_INFO="$(lipo -info "$APP_PATH/Contents/MacOS/ScrCtl")"
echo "$ARCH_INFO"
if [[ "$ARCH_INFO" != *"arm64"* || "$ARCH_INFO" != *"x86_64"* ]]; then
    echo "Expected both arm64 and x86_64 architectures in binary" >&2
    exit 1
fi

echo "Staging app and signing..."
STAGED_APP="$STAGE_DIR/ScrCtl.app"
ditto "$APP_PATH" "$STAGED_APP"

if [[ "$SIGN_ID" == "-" ]]; then
    codesign --force --deep --sign - \
        --entitlements "$ROOT_DIR/Resources/ScrCtl.entitlements" \
        --timestamp=none \
        "$STAGED_APP"
else
    codesign --force --deep --sign "$SIGN_ID" \
        --entitlements "$ROOT_DIR/Resources/ScrCtl.entitlements" \
        --options runtime \
        --timestamp \
        "$STAGED_APP"
fi

codesign --verify --deep --strict --verbose=2 "$STAGED_APP"

if [[ "$CAN_NOTARIZE" -eq 1 ]]; then
    echo "Notarizing ScrCtl.app with Apple notarytool..."
    ditto -c -k --keepParent "$STAGED_APP" "$NOTARY_ZIP"
    xcrun notarytool submit "$NOTARY_ZIP" \
        --key "$NOTARY_KEY_PATH" \
        --key-id "$NOTARY_KEY_ID" \
        --issuer "$NOTARY_ISSUER" \
        --wait
    rm -f "$NOTARY_ZIP"

    echo "Stapling notarization ticket to ScrCtl.app..."
    xcrun stapler staple "$STAGED_APP"
    xcrun stapler validate "$STAGED_APP"
    spctl --assess --type execute -vv "$STAGED_APP"
fi

ln -s /Applications "$STAGE_DIR/Applications"

echo "Creating compressed DMG at $DMG_PATH..."
rm -f "$DMG_PATH"
hdiutil create \
    -volname "ScrCtl ${VERSION}" \
    -srcfolder "$STAGE_DIR" \
    -ov \
    -format UDZO \
    -imagekey zlib-level=9 \
    "$DMG_PATH"

if [[ "$IS_DEVELOPER_ID" -eq 1 ]]; then
    echo "Signing DMG with Developer ID..."
    codesign --force --sign "$SIGN_ID" --timestamp "$DMG_PATH"
    codesign --verify --verbose=2 "$DMG_PATH"
fi

if [[ "$CAN_NOTARIZE" -eq 1 ]]; then
    echo "Notarizing DMG with Apple notarytool..."
    xcrun notarytool submit "$DMG_PATH" \
        --key "$NOTARY_KEY_PATH" \
        --key-id "$NOTARY_KEY_ID" \
        --issuer "$NOTARY_ISSUER" \
        --wait

    echo "Stapling notarization ticket to DMG..."
    xcrun stapler staple "$DMG_PATH"
    xcrun stapler validate "$DMG_PATH"
    spctl --assess --type open --context context:primary-signature -vv "$DMG_PATH"
fi

echo "Generating SHA256SUMS.txt..."
(cd "$DIST_DIR" && shasum -a 256 "$DMG_NAME" > "$(basename "$CHECKSUM_PATH")")
cat "$CHECKSUM_PATH"

rm -rf "$STAGE_DIR"
echo "Release artifacts ready:"
ls -lh "$DMG_PATH" "$CHECKSUM_PATH"
