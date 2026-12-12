#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
OUT="${1:-$ROOT/build}"
SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
REVISION="${GITHUB_SHA:-$(git -C "$ROOT" rev-parse HEAD 2>/dev/null || echo local)}"
[[ "$REVISION" =~ ^[a-zA-Z0-9._-]+$ ]] || REVISION=local
echo "PhiMod source revision: $REVISION"
mkdir -p "$OUT/PhiMod.framework"
bash "$ROOT/tools/build_shader_compiler.sh" "$OUT"
mkdir -p "$OUT/lua-obj"
objects=()
for source in "$ROOT"/PhiMod/Vendor/lua54/*.c "$ROOT"/PhiMod/Core/PMChapterVM.c; do
  obj="$OUT/lua-obj/$(basename "$source" .c).o"
  xcrun --sdk iphoneos clang -std=c99 -O2 -arch arm64 -isysroot "$SDK" -miphoneos-version-min=15.0 -fvisibility=hidden -c "$source" -o "$obj"
  objects+=("$obj")
done
echo "PhiMod build: explicit ImageIO + CoreMedia linkage (2026-10-25)"
xcrun --sdk iphoneos clang++ \
  -arch arm64 -isysroot "$SDK" -miphoneos-version-min=15.0 \
  -std=c++17 -fobjc-arc -fvisibility=hidden -dynamiclib \
  -DPM_BUILD_REVISION="\"$REVISION\"" \
  -framework UIKit \
  -framework Foundation \
  -framework CoreText \
  -framework CoreGraphics \
  -framework CoreImage \
  -framework QuartzCore \
  -framework Metal \
  -framework AVFoundation \
  -framework CoreMedia \
  -framework ImageIO \
  -framework UniformTypeIdentifiers \
  -Wl,-install_name,@rpath/PhiMod.framework/PhiMod \
  -Wl,-dead_strip \
  "$ROOT"/PhiMod/Sources/*.mm \
  "$ROOT"/PhiMod/NoiseGraph/*.mm \
  "$ROOT"/PhiMod/Vendor/PMZipVendor.cpp \
  "$ROOT"/PhiMod/Vendor/PMVorbisVendor.cpp \
  "${objects[@]}" \
  "$OUT/compiler-lib/libPMShaderCompiler.a" \
  -I"$ROOT/PhiMod/Vendor" \
  -o "$OUT/PhiMod.framework/PhiMod"
cp "$ROOT/PhiMod/Resources/Info.plist" "$OUT/PhiMod.framework/Info.plist"
cp "$ROOT/PhiMod/Resources/search.ttf" "$ROOT/PhiMod/Resources/search-LICENSE" "$OUT/PhiMod.framework/"
/usr/bin/codesign --force --sign - --timestamp=none "$OUT/PhiMod.framework"
echo "Built: $OUT/PhiMod.framework"
