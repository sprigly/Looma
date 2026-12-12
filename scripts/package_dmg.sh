#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_VERSION="$(tr -d '[:space:]' < "$ROOT_DIR/VERSION")"
APP_VERSION="${APP_VERSION#v}"
APP_NAME="拾光 · Looma"
APP_BUNDLE="$ROOT_DIR/build/${APP_NAME}.app"
DMG_NAME="${APP_NAME} v${APP_VERSION}.dmg"
DMG_PATH="$ROOT_DIR/build/${DMG_NAME}"
STAGE_DIR="$ROOT_DIR/build/.dmg_staging"

bundle_version() {
  plutil -extract CFBundleShortVersionString raw -o - "$APP_BUNDLE/Contents/Info.plist" 2>/dev/null
}

if [[ ! -d "$APP_BUNDLE" || "$(bundle_version || true)" != "$APP_VERSION" ]]; then
  "$ROOT_DIR/scripts/build_app.sh"
fi
[[ -n "$APP_VERSION" && "$(bundle_version)" == "$APP_VERSION" ]] || { echo "应用包与 VERSION 不一致" >&2; exit 1; }
codesign --verify --deep --strict "$APP_BUNDLE"

echo "▶ Packaging macOS DMG installer: $DMG_NAME ..."
rm -rf "$STAGE_DIR" "$DMG_PATH"
mkdir -p "$STAGE_DIR"

cp -R "$APP_BUNDLE" "$STAGE_DIR/"
ln -s /Applications "$STAGE_DIR/Applications"

hdiutil create \
  -volname "$APP_NAME" \
  -srcfolder "$STAGE_DIR" \
  -ov \
  -format UDZO \
  -imagekey zlib-level=9 \
  "$DMG_PATH"

rm -rf "$STAGE_DIR"

echo "✅ DMG installer ready: $DMG_PATH"
ls -lh "$DMG_PATH"
