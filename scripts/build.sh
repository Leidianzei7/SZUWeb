#!/bin/bash
# 构建 SZUWeb.app
#   ./scripts/build.sh            构建本机架构到 build/SZUWeb.app
#   ./scripts/build.sh --install  构建并安装到 /Applications（会先退出正在运行的实例）
#   ./scripts/build.sh --dmg      构建通用二进制（Apple Silicon + Intel）并打包 dist/SZUWeb-<版本>.dmg
#   ./scripts/build.sh --test     运行单元测试
#
# 分发签名（可选）：
#   SIGN_ID="Developer ID Application: 姓名 (TEAMID)"   使用开发者证书签名（否则 ad-hoc 签名）
#   NOTARY_PROFILE=配置名                                 用 `xcrun notarytool store-credentials` 保存的配置公证 DMG
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
MODE="${1:-}"

# 仅装有 Command Line Tools 时，新版 SwiftPM 默认构建系统不可用，使用 native。
SWIFT_FLAGS=(--package-path "$ROOT")
if swift build --help | grep -- '--build-system' >/dev/null; then
    SWIFT_FLAGS+=(--build-system native)
fi
CLT_FW=/Library/Developer/CommandLineTools/Library/Developer/Frameworks
APP_NAME=SZUWeb
BUNDLE_ID=com.szuweb.SZUWeb
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"
SIGN_ID="${SIGN_ID:-}"

if [[ "$MODE" == "--test" ]]; then
    if [[ "$(xcode-select -p)" == /Library/Developer/CommandLineTools ]]; then
        SWIFT_FLAGS+=(-Xswiftc "-F$CLT_FW" -Xlinker "-F$CLT_FW" -Xlinker -rpath -Xlinker "$CLT_FW")
    fi
    swift test "${SWIFT_FLAGS[@]}"
    exit 0
fi

build_arch() { # $1 = arm64 | x86_64，输出二进制路径
    local triple="$1-apple-macosx13.0"
    swift build "${SWIFT_FLAGS[@]}" -c release --triple "$triple" >&2 || return 1
    echo "$(swift build "${SWIFT_FLAGS[@]}" -c release --triple "$triple" --show-bin-path)/$APP_NAME"
}

mkdir -p build
if [[ "$MODE" == "--dmg" ]]; then
    echo "▸ 编译通用二进制（arm64 + x86_64）"
    ARM="$(build_arch arm64 2> >(grep -v deprecated >&2))"
    X86="$(build_arch x86_64 2> >(grep -v deprecated >&2))"
    BIN="$ROOT/build/$APP_NAME.universal"
    lipo -create "$ARM" "$X86" -output "$BIN"
    lipo -info "$BIN"
else
    echo "▸ 编译（release，本机架构）"
    swift build "${SWIFT_FLAGS[@]}" -c release 2> >(grep -v deprecated >&2)
    BIN="$(swift build "${SWIFT_FLAGS[@]}" -c release --show-bin-path)/$APP_NAME"
fi

APP="$ROOT/build/$APP_NAME.app"
echo "▸ 组装 $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/$APP_NAME"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/Sources/SZUWebCore/Resources/PortalMessages.json" "$APP/Contents/Resources/"
cp "$ROOT/LICENSE" "$APP/Contents/Resources/"
printf 'APPL????' > "$APP/Contents/PkgInfo"

ICONSET="$ROOT/build/AppIcon.iconset"
if [[ ! -f "$ROOT/build/AppIcon.icns" || "$ROOT/scripts/make_icon.swift" -nt "$ROOT/build/AppIcon.icns" ]]; then
    echo "▸ 生成图标"
    rm -rf "$ICONSET"
    swift "$ROOT/scripts/make_icon.swift" "$ICONSET" >/dev/null
    iconutil -c icns "$ICONSET" -o "$ROOT/build/AppIcon.icns"
fi
cp "$ROOT/build/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

if [[ -n "$SIGN_ID" ]]; then
    echo "▸ 签名（$SIGN_ID，启用 Hardened Runtime）"
    codesign --force --options runtime --timestamp --sign "$SIGN_ID" --identifier "$BUNDLE_ID" "$APP"
else
    echo "▸ 签名（ad-hoc）"
    codesign --force --sign - --identifier "$BUNDLE_ID" "$APP"
fi
codesign --verify --strict "$APP"

case "$MODE" in
--install)
    DEST=/Applications/$APP_NAME.app
    echo "▸ 安装到 $DEST"
    if pgrep -xq "$APP_NAME"; then
        osascript -e "tell application id \"$BUNDLE_ID\" to quit" >/dev/null 2>&1 || true
        sleep 1
        pkill -x "$APP_NAME" 2>/dev/null || true
    fi
    rm -rf "$DEST"
    ditto "$APP" "$DEST"
    echo "✔ 已安装。运行：open -a $APP_NAME"
    ;;
--dmg)
    DIST="$ROOT/dist"
    DMG="$DIST/$APP_NAME-$VERSION.dmg"
    STAGE="$ROOT/build/dmg"
    echo "▸ 打包 $DMG"
    rm -rf "$STAGE" && mkdir -p "$STAGE" "$DIST"
    ditto "$APP" "$STAGE/$APP_NAME.app"
    ln -s /Applications "$STAGE/Applications"
    cp "$ROOT/Resources/安装说明.txt" "$STAGE/安装说明.txt"
    rm -f "$DMG"
    hdiutil create -volname "$APP_NAME $VERSION" -srcfolder "$STAGE" -fs HFS+ \
        -format UDZO -imagekey zlib-level=9 -ov "$DMG" >/dev/null
    if [[ -n "$SIGN_ID" ]]; then
        codesign --force --timestamp --sign "$SIGN_ID" "$DMG"
        if [[ -n "${NOTARY_PROFILE:-}" ]]; then
            echo "▸ 公证（可能需要几分钟）"
            xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
            xcrun stapler staple "$DMG"
        fi
    fi
    hdiutil verify "$DMG" >/dev/null
    shasum -a 256 "$DMG" | awk '{print $1}' > "$DMG.sha256"
    echo "✔ 完成：${DMG}（$(du -h "$DMG" | cut -f1)）"
    echo "  SHA-256：$(cat "$DMG.sha256")"
    ;;
*)
    echo "✔ 完成：$APP"
    ;;
esac
