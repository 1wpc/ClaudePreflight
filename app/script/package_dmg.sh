#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUTPUT_DIR="${1:-$ROOT_DIR/dist}"
mkdir -p "$OUTPUT_DIR"
OUTPUT_DIR="$(cd "$OUTPUT_DIR" && pwd)"
"$ROOT_DIR/script/build_and_run.sh" --package
APP_BUNDLE="$ROOT_DIR/dist/ClaudePreflight.app"
VERSION=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$APP_BUNDLE/Contents/Info.plist")
VOLUME="Claude 启动前检查"
DESTINATION="$OUTPUT_DIR/ClaudePreflight-${VERSION}-macOS.dmg"
STAGING=$(/usr/bin/mktemp -d "$ROOT_DIR/dist/dmg.XXXXXX")
trap '/bin/rm -r "$STAGING"' EXIT
mkdir "$STAGING/volume"

/usr/bin/codesign --verify --strict "$APP_BUNDLE"
ARCHITECTURES=$(/usr/bin/lipo -archs "$APP_BUNDLE/Contents/MacOS/ClaudePreflight")
for ARCHITECTURE in arm64 x86_64; do
  [[ " $ARCHITECTURES " == *" $ARCHITECTURE "* ]] || exit 1
done
/usr/bin/ditto "$APP_BUNDLE" "$STAGING/volume/$VOLUME.app"
/bin/ln -s /Applications "$STAGING/volume/Applications"
cat > "$STAGING/volume/安装说明.txt" <<'TEXT'
Claude 启动前检查

把应用拖入 Applications（应用程序），再从「应用程序」打开。
支持 macOS 14 或更新系统，包含 Apple Silicon 与 Intel 版本。

这是独立的网络检查工具。应用本身无需管理员权限。
基础出口检查可独立使用。Mihomo 规则、节点和遥测路由核对需要 Clash Verge Rev
本地控制器。内置配置检查按「海外出口」「跳板」及配套断网开关的约定运行。

当前安装包使用临时代码签名，未使用 Developer ID 签名，也未经过 Apple 公证。
通过网络接收后，macOS 可能阻止首次启动。请核对来源后参考 Apple 的说明：
https://support.apple.com/zh-cn/102445
TEXT

/usr/bin/hdiutil create -fs HFS+ -format UDZO -volname "$VOLUME" \
  -srcfolder "$STAGING/volume" "$STAGING/install.dmg"
/usr/bin/hdiutil verify "$STAGING/install.dmg"
/bin/mv -f "$STAGING/install.dmg" "$DESTINATION"
printf '%s\n' "$DESTINATION"
