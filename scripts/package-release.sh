#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIST="$ROOT/dist"

RAW_VERSION="${1:-${SOLIXBAR_VERSION:-}}"
if [[ -z "$RAW_VERSION" ]]; then
  RAW_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$ROOT/Resources/Info.plist")"
fi
CLEAN_VERSION="${RAW_VERSION#v}"
TAG="v${CLEAN_VERSION}"
BUILD_NUMBER="${SOLIXBAR_BUILD_NUMBER:-$(git -C "$ROOT" rev-list --count HEAD 2>/dev/null || echo 1)}"
UNIVERSAL="${SOLIXBAR_UNIVERSAL:-1}"
ARCH_LABEL="universal"
if [[ "$UNIVERSAL" != "1" ]]; then
  ARCH_LABEL="$(uname -m)"
fi

SOLIXBAR_VERSION="$CLEAN_VERSION" \
SOLIXBAR_BUILD_NUMBER="$BUILD_NUMBER" \
SOLIXBAR_UNIVERSAL="$UNIVERSAL" \
"$ROOT/scripts/build-app.sh"

APP="$DIST/SolixBar.app"
ZIP_NAME="SolixBar-${TAG}-macos-${ARCH_LABEL}.zip"
DMG_NAME="SolixBar-${TAG}-macos-${ARCH_LABEL}.dmg"
ZIP_PATH="$DIST/$ZIP_NAME"
DMG_PATH="$DIST/$DMG_NAME"
SUMS_PATH="$DIST/SHA256SUMS.txt"

rm -f "$ZIP_PATH" "$DMG_PATH" "$SUMS_PATH"

echo "Packaging $ZIP_NAME..."
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP_PATH"

echo "Packaging $DMG_NAME..."
DMG_STAGE="$(/usr/bin/mktemp -d -t solixbar-dmg)"
trap 'rm -rf "$DMG_STAGE"' EXIT
cp -R "$APP" "$DMG_STAGE/SolixBar.app"
ln -s /Applications "$DMG_STAGE/Applications"

hdiutil create \
  -volname "SolixBar ${TAG}" \
  -srcfolder "$DMG_STAGE" \
  -ov \
  -format UDZO \
  "$DMG_PATH"

echo "Generating SHA-256 checksums..."
(
  cd "$DIST"
  shasum -a 256 "$DMG_NAME" "$ZIP_NAME" > "$SUMS_PATH"
)

echo "Release artifacts ready in $DIST:"
ls -lh "$DMG_PATH" "$ZIP_PATH" "$SUMS_PATH"
cat "$SUMS_PATH"
