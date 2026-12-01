#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SDK="$(/usr/bin/xcrun --sdk macosx --show-sdk-path)"
STAGE="$(mktemp -d "${TMPDIR:-/tmp}/klw-probe.XXXXXX")"
trap 'if [[ -d "$STAGE" && "${STAGE##*/}" == klw-probe.* ]]; then /bin/rm -rf -- "$STAGE"; fi' EXIT
/usr/bin/xcrun clang -O2 -fobjc-arc -isysroot "$SDK" -I "$ROOT/Sources" "$ROOT/Tests/NativeProbe.m" "$ROOT/Sources/Native.m" \
    -framework Foundation -framework IOKit -framework SystemConfiguration -o "$STAGE/klw-probe"
"$STAGE/klw-probe"
