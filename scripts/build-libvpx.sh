#!/usr/bin/env bash
# Builds libvpx's VP9 decoder as a static XCFramework for iOS, the iOS Simulator and macOS:
#   Packages/TributaryKit/Vendor/VPX.xcframework
# Needed for Telegram's video (WebM/VP9) stickers and emoji. Without it the app still builds
# and shows those stickers' still images.
#
# Usage: scripts/build-libvpx.sh   (needs Xcode command-line tools; takes a few minutes)
set -euo pipefail

VERSION="v1.15.2"
MIN_OS="26.0"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUTPUT="$ROOT/Packages/TributaryKit/Vendor/VPX.xcframework"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

git clone --depth 1 --branch "$VERSION" https://github.com/webmproject/libvpx "$WORK/src"

# build <name> <sdk> <arch> <target-triple>
build() {
    local name="$1" sdk="$2" arch="$3" triple="$4"
    local sdk_path; sdk_path="$(xcrun --sdk "$sdk" --show-sdk-path)"
    local cc; cc="$(xcrun --sdk "$sdk" --find clang)"
    local flags="-arch $arch -target $triple -isysroot $sdk_path -O3"
    local build_dir="$WORK/build-$name"
    mkdir -p "$build_dir"
    (
        cd "$build_dir"
        # generic-gnu = portable C (no hand-written assembly), which configures cleanly for every
        # Apple slice. Frames are decoded once into a cache, so SIMD isn't worth the build pain.
        CC="$cc" CXX="$cc" LD="$cc" AR="$(xcrun --find ar)" STRIP="$(xcrun --find strip)" \
        "$WORK/src/configure" \
            --target=generic-gnu \
            --prefix="$WORK/install-$name" \
            --extra-cflags="$flags" --extra-cxxflags="$flags" \
            --enable-static --disable-shared --enable-pic \
            --disable-vp8 --disable-vp9-encoder --enable-vp9-decoder \
            --disable-examples --disable-tools --disable-docs --disable-unit-tests \
            --disable-webm-io --disable-libyuv --disable-runtime-cpu-detect \
            --size-limit=4096x4096
        make -j"$(sysctl -n hw.ncpu)"
        make install
    )
}

build ios-arm64        iphoneos        arm64  "arm64-apple-ios$MIN_OS"
build sim-arm64        iphonesimulator arm64  "arm64-apple-ios$MIN_OS-simulator"
build sim-x86_64       iphonesimulator x86_64 "x86_64-apple-ios$MIN_OS-simulator"
build mac-arm64        macosx          arm64  "arm64-apple-macos$MIN_OS"
build mac-x86_64       macosx          x86_64 "x86_64-apple-macos$MIN_OS"

# fat <name> <slice>...  → a universal libvpx.a plus headers + module map
fat() {
    local name="$1"; shift
    local dir="$WORK/fat-$name"
    mkdir -p "$dir"
    local libs=()
    for slice in "$@"; do libs+=("$WORK/install-$slice/lib/libvpx.a"); done
    lipo -create "${libs[@]}" -output "$dir/libvpx.a"
    cp -R "$WORK/install-$1/include" "$dir/include"
    cat > "$dir/include/module.modulemap" <<'MAP'
module VPX {
    header "vpx/vpx_decoder.h"
    header "vpx/vp8dx.h"
    export *
}
MAP
}

fat ios ios-arm64
fat sim sim-arm64 sim-x86_64
fat mac mac-arm64 mac-x86_64

rm -rf "$OUTPUT"
xcodebuild -create-xcframework \
    -library "$WORK/fat-ios/libvpx.a" -headers "$WORK/fat-ios/include" \
    -library "$WORK/fat-sim/libvpx.a" -headers "$WORK/fat-sim/include" \
    -library "$WORK/fat-mac/libvpx.a" -headers "$WORK/fat-mac/include" \
    -output "$OUTPUT"

echo "Built $OUTPUT"
