#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
CONFIG="${1:-release}"
SIGN_IDENTITY="${SNAPPY_SIGN_IDENTITY:--}"

cd "$ROOT_DIR"

echo "Building Snappy ($CONFIG)..."
swift build -c "$CONFIG" --product Snappy

BIN_PATH="$(swift build -c "$CONFIG" --show-bin-path)/Snappy"
APP_DIR="$ROOT_DIR/build/Snappy.app"

rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

cp "$BIN_PATH" "$APP_DIR/Contents/MacOS/Snappy"
cp "$ROOT_DIR/Resources/Info.plist" "$APP_DIR/Contents/Info.plist"
if [[ -f "$ROOT_DIR/Resources/AppIcon.icns" ]]; then
    cp "$ROOT_DIR/Resources/AppIcon.icns" "$APP_DIR/Contents/Resources/AppIcon.icns"
fi
chmod +x "$APP_DIR/Contents/MacOS/Snappy"

echo "Signing Snappy.app with identity: $SIGN_IDENTITY"
codesign --force --deep --sign "$SIGN_IDENTITY" "$APP_DIR"

echo "Built bundle at: $APP_DIR"
echo "Run with: open \"$APP_DIR\""
