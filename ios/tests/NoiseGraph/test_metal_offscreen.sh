#!/usr/bin/env bash
# macOS host with Metal device; intentionally fails rather than passing on no GPU.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
build="${1:?supply a dedicated build directory}"
cmake -S "$here" -B "$build" -DCMAKE_BUILD_TYPE=Release -DPMNOISE_REQUIRE_METAL="${PMNOISE_REQUIRE_METAL:-ON}"
cmake --build "$build" --config Release --target pmnoise-metal-pixels --parallel 3
ctest --test-dir "$build" -C Release --output-on-failure -R '^pmnoise-metal-pixels$'
