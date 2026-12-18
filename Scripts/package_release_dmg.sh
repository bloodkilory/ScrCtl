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
DMG_NAME="ScrCtl-${VERSION}-macOS-universal.dmg"
DMG_PATH="$DIST_DIR/$DMG_NAME"
CHECKSUM_PATH="$DIST_DIR/SHA256SUMS.txt"

rm -rf "$DERIVED_DATA" "$STAGE_DIR"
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

echo "Staging app and applying ad-hoc signature..."
STAGED_APP="$STAGE_DIR/ScrCtl.app"
ditto "$APP_PATH" "$STAGED_APP"
codesign --force --deep --sign - --entitlements "$ROOT_DIR/Resources/ScrCtl.entitlements" --timestamp=none "$STAGED_APP"
codesign --verify --deep --strict "$STAGED_APP"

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

echo "Generating SHA256SUMS.txt..."
(cd "$DIST_DIR" && shasum -a 256 "$DMG_NAME" > "$(basename "$CHECKSUM_PATH")")
cat "$CHECKSUM_PATH"

rm -rf "$STAGE_DIR"
echo "Release artifacts ready:"
ls -lh "$DMG_PATH" "$CHECKSUM_PATH"
