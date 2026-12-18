#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

# Build products live under a `.noindex` folder so Spotlight / Alfred never list them as
# extra ScrCtl copies; /Applications/ScrCtl.app is the only installed app.
DERIVED_DATA="$ROOT_DIR/build.noindex"

# Pick the first valid Apple Development signing hash from the local keychain (fallback to ad-hoc "-")
SIGN_ID="$(security find-identity -v -p codesigning | awk '/Apple Development:/ {print $2; exit}')"
if [[ -z "${SIGN_ID:-}" ]]; then
    SIGN_ID="-"
fi
echo "Using signing identity: $SIGN_ID"

echo "Building Release configuration..."
xcodebuild -project ScrCtl.xcodeproj -scheme ScrCtl -configuration Release -derivedDataPath "$DERIVED_DATA" build

RELEASE_APP="$DERIVED_DATA/Build/Products/Release/ScrCtl.app"
DEBUG_APP="$DERIVED_DATA/Build/Products/Debug/ScrCtl.app"
DEST_APP="/Applications/ScrCtl.app"

if [[ ! -d "$RELEASE_APP" ]]; then
    echo "Release bundle not found at $RELEASE_APP" >&2
    exit 1
fi

echo "Terminating any running ScrCtl instances..."
pkill -x ScrCtl || true
sleep 0.5

echo "Copying bundle to /Applications/ScrCtl.app..."
rm -rf "$DEST_APP"
ditto "$RELEASE_APP" "$DEST_APP"

echo "Applying stable signature and verifying..."
codesign --force --deep --sign "$SIGN_ID" --entitlements "$ROOT_DIR/Resources/ScrCtl.entitlements" --timestamp=none "$DEST_APP"
codesign --verify --deep --strict "$DEST_APP"
codesign -dv --verbose=2 "$DEST_APP" 2>&1

LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
if [[ -x "$LSREGISTER" ]]; then
    "$LSREGISTER" -u "$DEBUG_APP" >/dev/null 2>&1 || true
    "$LSREGISTER" -u "$RELEASE_APP" >/dev/null 2>&1 || true
    "$LSREGISTER" -f -R -trusted "$DEST_APP" >/dev/null 2>&1 || true
fi

echo "Launching /Applications/ScrCtl.app..."
open -a "$DEST_APP"
sleep 1.0
pgrep -lf ScrCtl || true
