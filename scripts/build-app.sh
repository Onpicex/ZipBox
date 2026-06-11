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

echo "[3.5] 内嵌运行时:libarchive 系 dylib + 7zz + unar(自包含,分发无需 Homebrew)"
FRAMEWORKS="$APP/Contents/Frameworks"
HELPERS="$APP/Contents/Helpers"
mkdir -p "$FRAMEWORKS" "$HELPERS"

# 助手二进制(均已通过无网络门禁;7zz/unar 自身无 brew 依赖)
cp /opt/homebrew/bin/7zz "$HELPERS/7zz"
cp "$(realpath /opt/homebrew/bin/unar)" "$HELPERS/unar"
cp "$(realpath /opt/homebrew/bin/lsar)" "$HELPERS/lsar"
chmod 755 "$HELPERS"/*

# 递归收集 /opt/homebrew 的 dylib 依赖,改写为 @rpath
bundle_deps() {
    local bin="$1"
    otool -L "$bin" | awk 'NR>1 && /\/opt\/homebrew/ {print $1}' | while read -r dep; do
        local name
        name=$(basename "$dep")
        if [[ ! -f "$FRAMEWORKS/$name" ]]; then
            cp "$dep" "$FRAMEWORKS/$name"
            chmod u+w "$FRAMEWORKS/$name"
            install_name_tool -id "@rpath/$name" "$FRAMEWORKS/$name" 2>/dev/null
            bundle_deps "$FRAMEWORKS/$name"
        fi
        install_name_tool -change "$dep" "@rpath/$name" "$bin" 2>/dev/null
    done
}
bundle_deps "$APP/Contents/MacOS/ZipBox"
for h in "$HELPERS"/*; do bundle_deps "$h"; done
install_name_tool -add_rpath "@executable_path/../Frameworks" "$APP/Contents/MacOS/ZipBox" 2>/dev/null || true

# 自检:bundle 内不允许再出现任何 /opt/homebrew 引用
LEFT=$(find "$APP" -type f \( -perm -111 -o -name '*.dylib' \) -exec otool -L {} + 2>/dev/null | grep -c '/opt/homebrew' || true)
if [[ "$LEFT" -gt 0 ]]; then
    echo "❌ 仍有 $LEFT 处 /opt/homebrew 引用未内嵌"; exit 1
fi
echo "自包含检查 OK(无 /opt/homebrew 残留引用)"

# 对内嵌的助手与 dylib 同样跑无网络门禁
for b in "$HELPERS"/* "$FRAMEWORKS"/*; do
    "$ROOT/scripts/check-no-network.sh" "$b" >/dev/null || { echo "❌ $b 未过无网络门禁"; exit 1; }
done
echo "内嵌运行时全部通过无网络门禁"

echo "[4/5] 图标"
ICONSET="$ROOT/.build/ZipBox.iconset"
rm -rf "$ICONSET"
/usr/bin/python3 "$ROOT/scripts/make-icon.py" "$ICONSET" >/dev/null
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/ZipBox.icns"

echo "[5/5] ad-hoc 签名(逐个签内嵌二进制,再签 app)"
for b in "$FRAMEWORKS"/*.dylib "$HELPERS"/*; do
    codesign --force --sign - "$b" 2>/dev/null
done
codesign --force --sign - "$APP"
codesign --verify "$APP" && echo "签名 OK"

echo
echo "✅ 构建完成: $APP"
