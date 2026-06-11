#!/bin/bash
# 构建 ZipBox.app:release 编译 → 无网络门禁 → 组装 bundle → 图标 → ad-hoc 签名
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/ZipBox.app"
VERSION="0.1.0"

echo "[1/5] swift build -c release"
cd "$ROOT"
swift build -c release 2>&1 | tail -1

echo "[2/5] 无网络门禁"
"$ROOT/scripts/check-no-network.sh" "$ROOT/.build/release/ZipBox"

echo "[3/5] 组装 bundle"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$ROOT/.build/release/ZipBox" "$APP/Contents/MacOS/ZipBox"

# 文件关联:可打开的归档扩展名
DOC_EXTS=(zip 7z rar tar gz tgz bz2 tbz tbz2 xz txz zst tzst lz4 br cab iso cpio cpgz deb rpm lzh lha jar war ear epub cbz cbr xar)
EXT_XML=""
for e in "${DOC_EXTS[@]}"; do EXT_XML+="<string>$e</string>"; done

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>ZipBox</string>
    <key>CFBundleIdentifier</key><string>local.zipbox.app</string>
    <key>CFBundleName</key><string>ZipBox</string>
    <key>CFBundleDisplayName</key><string>ZipBox</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$VERSION</string>
    <key>CFBundleIconFile</key><string>ZipBox</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
    <key>NSHumanReadableCopyright</key><string>本地离线工具,无任何联网功能</string>
    <key>NSPrincipalClass</key><string>NSApplication</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>CFBundleDocumentTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeName</key><string>Archive</string>
            <key>CFBundleTypeRole</key><string>Viewer</string>
            <key>LSHandlerRank</key><string>Alternate</string>
            <key>CFBundleTypeExtensions</key>
            <array>$EXT_XML</array>
        </dict>
    </array>
</dict>
</plist>
PLIST

echo "[4/5] 图标"
ICONSET="$ROOT/.build/ZipBox.iconset"
rm -rf "$ICONSET"
/usr/bin/python3 "$ROOT/scripts/make-icon.py" "$ICONSET" >/dev/null
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/ZipBox.icns"

echo "[5/5] ad-hoc 签名"
codesign --force --deep --sign - "$APP"
codesign --verify "$APP" && echo "签名 OK"

echo
echo "✅ 构建完成: $APP"
