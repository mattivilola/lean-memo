#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 ILO Applications S.L.
# SPDX-License-Identifier: AGPL-3.0-or-later
#
# Builds whisper.cpp (pinned) from source as a static macOS XCFramework with
# Metal and Accelerate, into .vendor/whisper.xcframework at the repository
# root. whisper.cpp publishes no Swift package at this version, so Package.swift
# links the result as a local binary target. Needs CMake and full Xcode.
#
# Idempotent: when the XCFramework exists and its stamp records the same commit
# and the same hash of this script, nothing is built.
set -euo pipefail

TAG="v1.9.6"
COMMIT="96ec4d9823e9d0211944172da35f9f29134af990"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC_DIR="$ROOT_DIR/.cache/whisper.cpp"
OUT_DIR="$ROOT_DIR/.vendor"
FRAMEWORK="$OUT_DIR/whisper.xcframework"
STAMP="$OUT_DIR/whisper.stamp"
STAMP_VALUE="$COMMIT $(shasum -a 256 "${BASH_SOURCE[0]}" | cut -d ' ' -f 1)"

if [[ -d "$FRAMEWORK" && -f "$STAMP" && "$(cat "$STAMP")" == "$STAMP_VALUE" ]]; then
    exit 0
fi

command -v cmake >/dev/null || { echo "CMake is required to build whisper.cpp (brew install cmake)." >&2; exit 1; }

if [[ ! -d "$SRC_DIR/.git" ]]; then
    mkdir -p "$(dirname "$SRC_DIR")"
    git clone --quiet --depth 1 --branch "$TAG" https://github.com/ggml-org/whisper.cpp.git "$SRC_DIR"
fi
if [[ "$(git -C "$SRC_DIR" rev-parse HEAD)" != "$COMMIT" ]]; then
    echo "whisper.cpp checkout in $SRC_DIR is not at $COMMIT" >&2
    exit 1
fi

BUILD_DIR="$SRC_DIR/build"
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

STAGE_DIR="$BUILD_DIR/xcframework-stage"
rm -rf "$STAGE_DIR" "$FRAMEWORK" "$STAMP"
mkdir -p "$STAGE_DIR/headers" "$OUT_DIR"
find "$BUILD_DIR" -name '*.a' -not -path "$STAGE_DIR/*" -print0 | xargs -0 libtool -static -o "$STAGE_DIR/libwhisper-all.a"
cp "$SRC_DIR/include/whisper.h" "$SRC_DIR"/ggml/include/ggml*.h "$SRC_DIR/ggml/include/gguf.h" "$STAGE_DIR/headers/"
cat > "$STAGE_DIR/headers/module.modulemap" <<MODULEMAP
module whisper {
    header "whisper.h"
    export *
}
MODULEMAP
xcodebuild -create-xcframework -library "$STAGE_DIR/libwhisper-all.a" -headers "$STAGE_DIR/headers" -output "$FRAMEWORK"
echo "$STAMP_VALUE" > "$STAMP"
echo "Built $FRAMEWORK"
