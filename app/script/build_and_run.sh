#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-run}"
APP_NAME="ClaudePreflight"
BUNDLE_ID="local.claude-preflight"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_BUNDLE="$ROOT_DIR/dist/$APP_NAME.app"
APP_BINARY="$APP_BUNDLE/Contents/MacOS/$APP_NAME"
cd "$ROOT_DIR"

if [[ "$MODE" != "--package" ]]; then
  pkill -x "$APP_NAME" >/dev/null 2>&1 || true
fi
BUILD_OPTIONS=(-c debug)
if [[ "$MODE" == "--package" ]]; then
  BUILD_OPTIONS=(-c release --arch arm64 --arch x86_64)
fi
ICON_SOURCE="$ROOT_DIR/Assets/AppIcon.png"
if [[ ! -f "$ICON_SOURCE" ]]; then
  ICON_SOURCE="$ROOT_DIR/Assets/ClaudeMascot/waiting.png"
fi
ICON_SET="$ROOT_DIR/dist/AppIcon.iconset"
[[ -f "$ICON_SOURCE" ]] || { printf '%s\n' 'App icon artwork is missing.' >&2; exit 1; }
swift build "${BUILD_OPTIONS[@]}"
BUILD_BINARY="$(swift build "${BUILD_OPTIONS[@]}" --show-bin-path)/$APP_NAME"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources" "$ICON_SET"
cp "$BUILD_BINARY" "$APP_BINARY"
chmod +x "$APP_BINARY"
/usr/bin/ditto "$ROOT_DIR/Assets/ClaudeMascot" "$APP_BUNDLE/Contents/Resources/ClaudeMascot"

for points in 16 32 128 256 512; do
  /usr/bin/sips -z "$points" "$points" "$ICON_SOURCE" \
    --out "$ICON_SET/icon_${points}x${points}.png" >/dev/null
  doubled=$((points * 2))
  /usr/bin/sips -z "$doubled" "$doubled" "$ICON_SOURCE" \
    --out "$ICON_SET/icon_${points}x${points}@2x.png" >/dev/null
done
/usr/bin/iconutil -c icns -o "$APP_BUNDLE/Contents/Resources/AppIcon.icns" "$ICON_SET"

cat > "$APP_BUNDLE/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>$APP_NAME</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleName</key><string>Claude 启动前检查</string>
  <key>CFBundleDisplayName</key><string>Claude 启动前检查</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.4.1</string>
  <key>CFBundleVersion</key><string>7</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST
/usr/bin/codesign --force --sign - "$APP_BUNDLE"

open_app() {
  /usr/bin/open -n "$APP_BUNDLE"
}

case "$MODE" in
  run) open_app ;;
  --package) printf '%s\n' "$APP_BUNDLE" ;;
  --debug) lldb -- "$APP_BINARY" ;;
  --logs)
    open_app
    /usr/bin/log stream --info --style compact --predicate "process == \"$APP_NAME\""
    ;;
  --telemetry)
    open_app
    /usr/bin/log stream --info --style compact --predicate "subsystem == \"$BUNDLE_ID\""
    ;;
  --verify)
    open_app
    sleep 1
    pgrep -x "$APP_NAME" >/dev/null
    ;;
  *) echo "Usage: $0 [--package|--debug|--logs|--telemetry|--verify]" >&2; exit 2 ;;
esac
