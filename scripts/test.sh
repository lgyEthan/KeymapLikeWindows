#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SDK="$(/usr/bin/xcrun --sdk macosx --show-sdk-path)"
ARCH="$(/usr/bin/uname -m)"
BUILD="$(mktemp -d "${TMPDIR:-/tmp}/klw-test.XXXXXX")"
trap 'if [[ -d "$BUILD" && "${BUILD##*/}" == klw-test.* ]]; then /bin/rm -rf -- "$BUILD"; fi' EXIT
/usr/bin/xcrun clang -O2 -fobjc-arc -target "$ARCH-apple-macos13.0" -isysroot "$SDK" -c "$ROOT/Sources/Native.m" -o "$BUILD/Native.o"
/usr/bin/xcrun swiftc -O -swift-version 5 -target "$ARCH-apple-macos13.0" -sdk "$SDK" -module-cache-path "$BUILD/module-cache" -Xcc "-fmodules-cache-path=$BUILD/module-cache" -import-objc-header "$ROOT/Sources/Native.h" \
    "$ROOT/Sources/Models.swift" "$ROOT/Sources/Storage.swift" "$ROOT/Sources/Backend.swift" "$ROOT/Sources/Controller.swift" "$ROOT/Sources/TerminalHomeEnd.swift" "$ROOT/Sources/KeyTest.swift" "$ROOT/Sources/SlackHomeEnd.swift" "$ROOT/Sources/Agent.swift" "$ROOT/Tests/main.swift" "$BUILD/Native.o" \
    -framework Foundation -framework AppKit -framework ApplicationServices -framework CoreGraphics -framework IOKit -framework SystemConfiguration -framework Carbon -framework SwiftUI -o "$BUILD/keymap-tests"
"$BUILD/keymap-tests"
