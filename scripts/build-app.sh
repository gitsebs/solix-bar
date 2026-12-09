#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIST="$ROOT/dist"
APP="$DIST/SolixBar.app"
STAGE="$(/usr/bin/mktemp -d -t solixbar-stage)"
trap 'rm -rf "$STAGE"' EXIT

VERSION="${SOLIXBAR_VERSION:-}"
BUILD_NUMBER="${SOLIXBAR_BUILD_NUMBER:-}"
UNIVERSAL="${SOLIXBAR_UNIVERSAL:-0}"
SIGN_IDENTITY="${SOLIXBAR_SIGN_IDENTITY:--}"

echo "Validating Info.plist..."
plutil -lint "$ROOT/Resources/Info.plist"

BUILD_ARGS=(--package-path "$ROOT" -c release --product SolixBar)
if [[ "$UNIVERSAL" == "1" ]]; then
  echo "Building SolixBar (release, universal arm64 + x86_64)..."
  BUILD_ARGS+=(--arch arm64 --arch x86_64)
else
  echo "Building SolixBar (release)..."
fi

swift build "${BUILD_ARGS[@]}"
BIN_DIR="$(swift build "${BUILD_ARGS[@]}" --show-bin-path)"
BINARY="$BIN_DIR/SolixBar"

if [[ ! -x "$BINARY" ]]; then
  echo "Expected built binary at $BINARY" >&2
  exit 1
fi

STAGED_APP="$STAGE/SolixBar.app"
STAGED_PLIST="$STAGED_APP/Contents/Info.plist"
mkdir -p "$STAGED_APP/Contents/MacOS" "$STAGED_APP/Contents/Resources"
cp "$ROOT/Resources/Info.plist" "$STAGED_PLIST"
cp "$BINARY" "$STAGED_APP/Contents/MacOS/SolixBar"

if [[ -n "$VERSION" ]]; then
  CLEAN_VERSION="${VERSION#v}"
  /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $CLEAN_VERSION" "$STAGED_PLIST"
fi

if [[ -n "$BUILD_NUMBER" ]]; then
  /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_NUMBER" "$STAGED_PLIST"
fi

plutil -lint "$STAGED_PLIST"

echo "Signing SolixBar.app (identity: $SIGN_IDENTITY)..."
codesign --force --deep --sign "$SIGN_IDENTITY" "$STAGED_APP"
codesign --verify --strict "$STAGED_APP"

mkdir -p "$DIST"
rm -rf "$APP"
mv "$STAGED_APP" "$APP"

FINAL_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
FINAL_BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Contents/Info.plist")"
echo "Built: $APP (v$FINAL_VERSION build $FINAL_BUILD)"
