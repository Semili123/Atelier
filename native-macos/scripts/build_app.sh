#!/usr/bin/env bash
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REPO="$(cd "$HERE/.." && pwd)"
APP="$HERE/build/AtelierNative.app"
BIN_DIR="$HERE/.build/release"
ICON_SRC="$HERE/Resources/AppIcon.icns"
VERSION="$(tr -d '[:space:]' < "$HERE/VERSION")"
if [[ -n "${ATELIER_NATIVE_VERSION:-}" && "${ATELIER_NATIVE_VERSION}" != "$VERSION" ]]; then
  echo "VERSION mismatch: VERSION=$VERSION, ATELIER_NATIVE_VERSION=${ATELIER_NATIVE_VERSION}" >&2
  exit 1
fi

cd "$HERE"
echo "==> swift build -c release"
swift build -c release

# 先跑数据解析与只读安全自检，不启动 GUI
if [[ "${SKIP_SELF_TEST:-0}" != "1" ]]; then
  echo "==> self-test (hermetic fixture: prompt/SSE/storage checks)"
  # P1-22：自检代码用 -D ATELIER_SELF_TEST 编译到独立 debug 二进制，release 发布包不包含任何自检代码。
  swift build -Xswiftc -D -Xswiftc ATELIER_SELF_TEST
  # P0-02：自检完全隔离且不读取用户真实数据（不复制 shards/media/密钥），由程序写入最小夹具。
  SELFTEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/atelier-selftest.XXXXXX")"
  trap 'rm -rf "$SELFTEST_DIR"' EXIT
  ATELIER_SELF_TEST_HERMETIC=1 ATELIER_DATA_DIR="$SELFTEST_DIR" "$HERE/.build/debug/AtelierNative" --self-test
  rm -rf "$SELFTEST_DIR"
  trap - EXIT
fi

echo "==> assemble $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/AtelierNative" "$APP/Contents/MacOS/AtelierNative"
if [[ -f "$ICON_SRC" ]]; then
  cp "$ICON_SRC" "$APP/Contents/Resources/AppIcon.icns"
fi
# P3-04：许可证随应用包分发
if [[ -f "$REPO/LICENSE" ]]; then
  cp "$REPO/LICENSE" "$APP/Contents/Resources/LICENSE"
fi
# P1-23：第三方来源与许可声明随应用包分发（设置 → 数据与备份 → 开源许可可查看）
if [[ -f "$REPO/THIRD_PARTY_NOTICES.md" ]]; then
  cp "$REPO/THIRD_PARTY_NOTICES.md" "$APP/Contents/Resources/THIRD_PARTY_NOTICES.md"
fi

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>zh_CN</string>
  <key>CFBundleDisplayName</key>
  <string>灯下</string>
  <key>CFBundleExecutable</key>
  <string>AtelierNative</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleIdentifier</key>
  <string>com.atelier.mac</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>灯下</string>
  <key>CFBundleGetInfoString</key>
  <string>灯下 Fablewick · 本地 AI 角色故事工作室</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>$VERSION</string>
  <key>CFBundleVersion</key>
  <string>$VERSION</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>NSPrincipalClass</key>
  <string>NSApplication</string>
  <key>LSApplicationCategoryType</key>
  <string>public.app-category.entertainment</string>
  <key>NSAppTransportSecurity</key>
  <dict>
    <key>NSAllowsLocalNetworking</key>
    <true/>
  </dict>
</dict>
</plist>
PLIST

# ad-hoc 本地签名，不开 App Sandbox 以便读取/原子写回用户会话分片
codesign --force --deep --sign - --identifier com.atelier.mac "$APP" >/dev/null 2>&1 || codesign --force --sign - "$APP"
codesign --verify --deep --strict "$APP"

echo "==> built: $APP"
