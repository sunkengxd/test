#!/usr/bin/env bash
# Regenerates Packages/TributaryKit/Vendor/libvpx (the VP9 decoder sources the app compiles) from a
# libvpx release. Only needed when moving to a new libvpx version; normal builds need nothing.
#
# Usage: scripts/update-libvpx.sh [tag]    (default: v1.15.2, the vendored version)
# Works on macOS or Linux with git, make and a C compiler.
set -euo pipefail

TAG="${1:-v1.15.2}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEST="$ROOT/Packages/TributaryKit/Vendor/libvpx"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

git clone --quiet --depth 1 --branch "$TAG" https://github.com/webmproject/libvpx "$WORK/src"
mkdir "$WORK/build"
cd "$WORK/build"
# generic-gnu: portable C only, so the generated config is the same for every Apple platform and
# architecture. Frames are decoded once into the animation cache, so SIMD isn't needed.
# Run configure by relative path so make logs source paths as ../src/…, which the source list relies on.
../src/configure --target=generic-gnu --enable-static --disable-shared --enable-pic \
    --disable-vp8 --disable-vp9-encoder --enable-vp9-decoder \
    --disable-examples --disable-tools --disable-docs --disable-unit-tests \
    --disable-webm-io --disable-libyuv --disable-runtime-cpu-detect --size-limit=4096x4096 >/dev/null
make -j4 V=1 libvpx.a > make.log

# Exactly the C files the decoder-only build compiles, minus the encoder API the decoder doesn't use.
SOURCES=$(grep -oE -- "-c -o [^ ]+\.c\.o [^ ]+\.c" make.log | awk '{print $NF}' | sed 's#^\.\./src/##' \
    | grep -v -e '^vpx_config\.c$' -e '^vpx/src/vpx_encoder\.c$' | sort)

# Keep Tributary's shim and notes; replace everything else.
cp -R "$DEST/shim" "$WORK/shim"
cp "$DEST/VENDORED.md" "$WORK/VENDORED.md"
rm -rf "$DEST"
mkdir -p "$DEST/config"
cd "$WORK/src"
for file in $SOURCES; do mkdir -p "$DEST/$(dirname "$file")"; cp "$file" "$DEST/$file"; done
for dir in vpx vpx/internal vpx_dsp vpx_mem vpx_mem/include vpx_ports vpx_scale vpx_util vp9 vp9/common vp9/decoder; do
    mkdir -p "$DEST/$dir"
    cp "$dir"/*.h "$DEST/$dir/" 2>/dev/null || true
done
cp "$WORK/build/"{vpx_config.h,vpx_config.c,vp9_rtcd.h,vpx_dsp_rtcd.h,vpx_scale_rtcd.h,vpx_version.h} "$DEST/config/"
cp LICENSE PATENTS AUTHORS "$DEST/"
cp -R "$WORK/shim" "$DEST/shim"
sed -E "s/libvpx at \`[^\`]+\`/libvpx at \`$TAG\`/" "$WORK/VENDORED.md" > "$DEST/VENDORED.md"
echo "Updated $DEST to $TAG — rebuild and run the TributaryAnimation tests."
