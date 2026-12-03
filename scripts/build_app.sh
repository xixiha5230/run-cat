#!/bin/bash
# 构建 RunCat.app（无需 Xcode，仅需 Command Line Tools）
set -euo pipefail

cd "$(dirname "$0")/.."
CONFIG="${1:-release}"
APP_DIR="build/RunCat.app"
UNIVERSAL="${RUNCAT_UNIVERSAL:-0}"

# 本机只有 Command Line Tools，且默认 SDK 可能比 swiftc 新，导致
# "SDK is not supported by the compiler"。优先使用随 CLT 安装的旧一档 SDK。
if [ -z "${SDKROOT:-}" ]; then
    if [ -d "/Library/Developer/CommandLineTools/SDKs/MacOSX15.4.sdk" ]; then
        export SDKROOT="/Library/Developer/CommandLineTools/SDKs/MacOSX15.4.sdk"
    else
        export SDKROOT="$(xcrun --show-sdk-path)"
    fi
fi
export CLANG_MODULE_CACHE_PATH="${PWD}/.build/modulecache"
export SWIFTPM_MODULECACHE_OVERRIDE="${PWD}/.build/modulecache"
SPM_FLAGS=(
    --disable-sandbox
    --cache-path "${PWD}/.build/spm-cache"
    --config-path "${PWD}/.build/spm-config"
    --security-path "${PWD}/.build/spm-security"
)

echo "==> swift build -c $CONFIG"
if [[ "$UNIVERSAL" == "1" ]]; then
    ARCH_BINARIES=()
    for TRIPLE in arm64-apple-macosx13.0 x86_64-apple-macosx13.0; do
        ARCH="${TRIPLE%%-*}"
        SCRATCH=".build/universal-$ARCH"
        echo "==> 构建 $ARCH"
        swift build \
            -c "$CONFIG" \
            --triple "$TRIPLE" \
            --scratch-path "$SCRATCH" \
            "${SPM_FLAGS[@]}"
        BINARY="$SCRATCH/$ARCH-apple-macosx/$CONFIG/RunCat"
        if [[ ! -f "$BINARY" ]]; then
            echo "找不到 $ARCH 构建产物: $BINARY" >&2
            exit 1
        fi
        ARCH_BINARIES+=("$BINARY")
    done
    mkdir -p build
    BIN_PATH="build/RunCat-universal"
    echo "==> 合并通用二进制"
    lipo -create "${ARCH_BINARIES[@]}" -output "$BIN_PATH"
    lipo -info "$BIN_PATH"
else
    swift build -c "$CONFIG" "${SPM_FLAGS[@]}"
    BIN_PATH=".build/$CONFIG/RunCat"
fi

echo "==> 打包 $APP_DIR"
rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"
cp "$BIN_PATH" "$APP_DIR/Contents/MacOS/RunCat"
cp "Resources/Info.plist" "$APP_DIR/Contents/Info.plist"
if [[ -n "${RUNCAT_VERSION:-}" ]]; then
    plutil -replace CFBundleShortVersionString -string "$RUNCAT_VERSION" \
        "$APP_DIR/Contents/Info.plist"
fi
if [[ -n "${RUNCAT_BUILD_NUMBER:-}" ]]; then
    plutil -replace CFBundleVersion -string "$RUNCAT_BUILD_NUMBER" \
        "$APP_DIR/Contents/Info.plist"
fi
if [ -d "Resources/Pet" ]; then
    cp -R "Resources/Pet" "$APP_DIR/Contents/Resources/Pet"
fi
if [ -d "Resources/PetSkins" ]; then
    cp -R "Resources/PetSkins" "$APP_DIR/Contents/Resources/PetSkins"
fi
echo "==> 生成图标"
mkdir -p build
"$BIN_PATH" --render-icon build/icon_1024.png

ICONSET="build/AppIcon.iconset"
rm -rf "$ICONSET"
mkdir -p "$ICONSET"
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" build/icon_1024.png --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
    double=$((size * 2))
    sips -z "$double" "$double" build/icon_1024.png --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
python3 scripts/make_icns.py "$ICONSET" build/AppIcon.icns
cp build/AppIcon.icns "$APP_DIR/Contents/Resources/AppIcon.icns"

xattr -cr "$APP_DIR"
if [[ -n "${RUNCAT_CODE_SIGN_IDENTITY:-}" ]]; then
    echo "==> Developer ID 签名"
    codesign \
        --force \
        --options runtime \
        --timestamp \
        --sign "$RUNCAT_CODE_SIGN_IDENTITY" \
        "$APP_DIR"
else
    echo "==> ad-hoc 签名"
    codesign --force --deep --sign - "$APP_DIR" >/dev/null
fi
codesign --verify --deep --strict --verbose=2 "$APP_DIR"

echo "完成: $(pwd)/$APP_DIR"
echo "运行: open $APP_DIR"
