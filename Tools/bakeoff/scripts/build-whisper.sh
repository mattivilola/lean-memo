#!/bin/bash
# SPDX-FileCopyrightText: 2026 ILO Applications S.L.
# SPDX-License-Identifier: AGPL-3.0-or-later
#
# Builds whisper.cpp (pinned) as a static macOS XCFramework with Metal and
# Accelerate. whisper.cpp ships no Swift package at this version, so the
# bakeoff package links the result as a local binary target.
set -euo pipefail

TAG="v1.9.6"
COMMIT="96ec4d9823e9d0211944172da35f9f29134af990"
PACKAGE_DIR="$(cd "$(dirname "$0")/.." && pwd)"
SRC_DIR="$PACKAGE_DIR/../../internal/bakeoff/vendor/whisper.cpp"
OUT_DIR="$PACKAGE_DIR/.vendor"

if [ ! -d "$SRC_DIR/.git" ]; then
    mkdir -p "$(dirname "$SRC_DIR")"
    git clone --quiet --depth 1 --branch "$TAG" https://github.com/ggml-org/whisper.cpp.git "$SRC_DIR"
fi
if [ "$(git -C "$SRC_DIR" rev-parse HEAD)" != "$COMMIT" ]; then
    echo "whisper.cpp checkout is not at $COMMIT" >&2
    exit 1
fi

BUILD_DIR="$SRC_DIR/build-bakeoff"
cmake -S "$SRC_DIR" -B "$BUILD_DIR" \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_OSX_ARCHITECTURES=arm64 \
    -DCMAKE_OSX_DEPLOYMENT_TARGET=26.0 \
    -DBUILD_SHARED_LIBS=OFF \
    -DWHISPER_BUILD_EXAMPLES=OFF \
    -DWHISPER_BUILD_TESTS=OFF \
    -DWHISPER_BUILD_SERVER=OFF \
    -DGGML_METAL=ON \
    -DGGML_METAL_EMBED_LIBRARY=ON \
    -DGGML_ACCELERATE=ON \
    -DGGML_BLAS=OFF \
    -DGGML_OPENMP=OFF \
    -DGGML_NATIVE=OFF
cmake --build "$BUILD_DIR" --config Release -j "$(sysctl -n hw.ncpu)" --target whisper

rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR/headers"
libtool -static -o "$OUT_DIR/libwhisper-all.a" $(find "$BUILD_DIR" -name '*.a')
cp "$SRC_DIR/include/whisper.h" "$SRC_DIR"/ggml/include/ggml*.h "$SRC_DIR/ggml/include/gguf.h" "$OUT_DIR/headers/"
cat > "$OUT_DIR/headers/module.modulemap" <<MODULEMAP
module whisper {
    header "whisper.h"
    export *
}
MODULEMAP
xcodebuild -create-xcframework -library "$OUT_DIR/libwhisper-all.a" -headers "$OUT_DIR/headers" -output "$OUT_DIR/whisper.xcframework"
echo "Built $OUT_DIR/whisper.xcframework"
