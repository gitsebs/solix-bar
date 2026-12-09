#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIST="$ROOT/dist"
APP="$DIST/SolixBar.app"
STAGE="$(/usr/bin/mktemp -d -t solixbar-stage)"
trap 'rm -rf "$STAGE"' EXIT

echo "Validating Info.plist..."
plutil -lint "$ROOT/Resources/Info.plist"

echo "Building SolixBar (release)..."
swift build --package-path "$ROOT" -c release --product SolixBar
BIN_DIR="$(swift build --package-path "$ROOT" -c release --show-bin-path)"
BINARY="$BIN_DIR/SolixBar"

if [[ ! -x "$BINARY" ]]; then
  echo "Expected built binary at $BINARY" >&2
  exit 1
fi

STAGED_APP="$STAGE/SolixBar.app"
mkdir -p "$STAGED_APP/Contents/MacOS" "$STAGED_APP/Contents/Resources"
cp "$ROOT/Resources/Info.plist" "$STAGED_APP/Contents/Info.plist"
cp "$BINARY" "$STAGED_APP/Contents/MacOS/SolixBar"

SIGN_IDENTITY="${SOLIXBAR_SIGN_IDENTITY:--}"
echo "Signing SolixBar.app (identity: $SIGN_IDENTITY)..."
codesign --force --deep --sign "$SIGN_IDENTITY" "$STAGED_APP"
codesign --verify --strict "$STAGED_APP"

mkdir -p "$DIST"
rm -rf "$APP"
mv "$STAGED_APP" "$APP"

echo "Built: $APP"
