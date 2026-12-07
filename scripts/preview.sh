#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SDK="$(/usr/bin/xcrun --sdk macosx --show-sdk-path)"
ARCH="$(/usr/bin/uname -m)"
STAGE="$(mktemp -d "${TMPDIR:-/tmp}/klw-preview.XXXXXX")"
trap 'if [[ -d "$STAGE" && "${STAGE##*/}" == klw-preview.* ]]; then /bin/rm -rf -- "$STAGE"; fi' EXIT
/usr/bin/xcrun clang -O2 -fobjc-arc -target "$ARCH-apple-macos13.0" -isysroot "$SDK" -c "$ROOT/Sources/Native.m" -o "$STAGE/Native.o"
/usr/bin/xcrun swiftc -O -whole-module-optimization -swift-version 5 -target "$ARCH-apple-macos13.0" -sdk "$SDK" -D PREVIEW_RENDER \
    -module-cache-path "$STAGE/module-cache" -Xcc "-fmodules-cache-path=$STAGE/module-cache" -import-objc-header "$ROOT/Sources/Native.h" \
    "$ROOT/Sources/Models.swift" "$ROOT/Sources/Storage.swift" "$ROOT/Sources/Backend.swift" "$ROOT/Sources/Controller.swift" "$ROOT/Sources/TerminalHomeEnd.swift" "$ROOT/Sources/App.swift" "$ROOT/Sources/ModifierLayoutPicker.swift" "$ROOT/Sources/KeyTest.swift" "$ROOT/Tests/Preview.swift" "$STAGE/Native.o" \
    -framework Foundation -framework AppKit -framework CoreGraphics -framework IOKit -framework SystemConfiguration -framework Carbon -framework ServiceManagement -framework SwiftUI -o "$STAGE/render"
"$STAGE/render" "$ROOT/Resources/AppIcon.png" "$ROOT/docs/App-preview.png"
"$STAGE/render" "$ROOT/Resources/AppIcon.png" "$ROOT/docs/Layout-picker.png" layout-a-dark
if [[ -n "${KLW_PREVIEW_QA_DIR:-}" ]]; then
    for scenario in dark slots-assigned-dark layout-a-dark layout-b-dark layout-b-assigned-dark recovery preferences details mac-defaults mac-defaults-blocked mac-defaults-prepare applying keymap-mismatch test-keys; do
        "$STAGE/render" "$ROOT/Resources/AppIcon.png" "$KLW_PREVIEW_QA_DIR/$scenario.png" "$scenario"
    done
fi
