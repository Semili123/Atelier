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
  echo "==> self-test (data checks + prompt/SSE unit checks)"
  # 自检在隔离副本上运行，绝不改写真实用户的 shards/ 与 Key 文件
  SELFTEST_DIR="$(mktemp -d "${TMPDIR:-/tmp}/atelier-selftest.XXXXXX")"
  trap 'rm -rf "$SELFTEST_DIR"' EXIT
  REAL_DATA="${ATELIER_REAL_DATA_DIR:-$HOME/Library/Application Support/com.atelier.mac}"
  if [[ -d "$REAL_DATA/shards" ]]; then
    cp -R "$REAL_DATA/shards" "$SELFTEST_DIR/shards"
  fi
  if [[ -d "$REAL_DATA/media" ]]; then
    cp -R "$REAL_DATA/media" "$SELFTEST_DIR/media"
  fi
  if [[ -f "$REAL_DATA/native-api-keys.json" ]]; then
    cp "$REAL_DATA/native-api-keys.json" "$SELFTEST_DIR/native-api-keys.json"
  fi
  ATELIER_DATA_DIR="$SELFTEST_DIR" ATELIER_KEYCHAIN_SERVICE="com.atelier.native.selftest.$$" "$BIN_DIR/AtelierNative" --self-test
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
  <string>com.atelier.native-sample</string>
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
codesign --force --deep --sign - --identifier com.atelier.native-sample "$APP" >/dev/null 2>&1 || codesign --force --sign - "$APP"
codesign --verify --deep --strict "$APP"

echo "==> built: $APP"
