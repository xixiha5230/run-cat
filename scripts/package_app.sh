#!/bin/bash
# 把 build/RunCat.app 打包成可分发的 ZIP / DMG。
set -euo pipefail

cd "$(dirname "$0")/.."
APP_DIR="build/RunCat.app"
OUT_DIR="build/release"
DMG_STAGE="build/dmg"
ZIP_STAGE="build/zip"

if [[ ! -d "$APP_DIR" ]]; then
    echo "找不到 $APP_DIR，请先运行 scripts/build_app.sh" >&2
    exit 1
fi

VERSION="${RUNCAT_VERSION:-$(
    /usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" \
        "$APP_DIR/Contents/Info.plist"
)}"
ARCH="${RUNCAT_ARCH_LABEL:-$(uname -m)}"
LABEL="${RUNCAT_DISTRIBUTION_LABEL:-adhoc}"
BASENAME="RunCat-${VERSION}-macOS-${ARCH}-${LABEL}"

rm -rf "$OUT_DIR" "$DMG_STAGE" "$ZIP_STAGE"
mkdir -p "$OUT_DIR" "$DMG_STAGE" "$ZIP_STAGE"

echo "==> 生成 ZIP"
ZIP_PATH="$OUT_DIR/$BASENAME.zip"
ditto "$APP_DIR" "$ZIP_STAGE/RunCat.app"
cp Resources/INSTALL.txt "$ZIP_STAGE/INSTALL.txt"
ditto -c -k --norsrc --noextattr --noqtn "$ZIP_STAGE" "$ZIP_PATH"

echo "==> 生成 DMG"
ditto "$APP_DIR" "$DMG_STAGE/RunCat.app"
cp Resources/INSTALL.txt "$DMG_STAGE/INSTALL.txt"
ln -s /Applications "$DMG_STAGE/Applications"
DMG_PATH="$OUT_DIR/$BASENAME.dmg"
hdiutil create \
    -volname "RunCat" \
    -srcfolder "$DMG_STAGE" \
    -ov \
    -format UDZO \
    "$DMG_PATH" >/dev/null

if [[ -n "${RUNCAT_CODE_SIGN_IDENTITY:-}" ]]; then
    echo "==> 签名 DMG"
    codesign --force --timestamp --sign "$RUNCAT_CODE_SIGN_IDENTITY" "$DMG_PATH"
fi

echo "==> 生成校验和"
(
    cd "$OUT_DIR"
    shasum -a 256 ./*.zip ./*.dmg > SHA256SUMS.txt
)

echo "完成:"
ls -lh "$OUT_DIR"
