#!/bin/bash
# 把 release 二进制组装成无签名 .app(自用,双击即玩)
set -e
APP_NAME="QTetris"
cd "$(dirname "$0")/.."
ROOT="$(pwd)"

echo "==> swift build -c release"
swift build -c release

BIN_PATH="$ROOT/.build/release"
APP_DIR="$ROOT/build/${APP_NAME}.app"
rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

# 复制二进制
cp "$BIN_PATH/$APP_NAME" "$APP_DIR/Contents/MacOS/$APP_NAME"

# 复制 SwiftPM 资源 bundle(Bundle.module 靠它找资源)
if compgen -G "$BIN_PATH/${APP_NAME}_*.bundle" > /dev/null; then
    for b in "$BIN_PATH"/${APP_NAME}_*.bundle; do
        cp -R "$b" "$APP_DIR/Contents/MacOS/"
    done
fi

# 复制应用图标(若存在)
ICON_SRC="$ROOT/scripts/AppIcon.icns"
ICON_PLIST=""
if [ -f "$ICON_SRC" ]; then
    cp "$ICON_SRC" "$APP_DIR/Contents/Resources/AppIcon.icns"
    ICON_PLIST="    <key>CFBundleIconFile</key><string>AppIcon</string>"
fi

# Info.plist
cat > "$APP_DIR/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>${APP_NAME}</string>
    <key>CFBundleDisplayName</key><string>QTetris 单机版</string>
    <key>CFBundleIdentifier</key><string>local.wangjin.qtetris</string>
    <key>CFBundleVersion</key><string>1.0</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>CFBundleExecutable</key><string>${APP_NAME}</string>
    <key>CFBundlePackageType</key><string>APPL</string>
${ICON_PLIST}
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST

# ad-hoc 签名(避免 Gatekeeper 直接拒)
codesign --force --deep --sign - "$APP_DIR" 2>/dev/null || true

# 刷新 Finder 图标缓存(否则可能不显示新图标)
touch "$APP_DIR"

echo "==> 完成: $APP_DIR"
