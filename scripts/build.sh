#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="${1:?Pass a staging directory for the app bundle}"
SDK="$(/usr/bin/xcrun --sdk macosx --show-sdk-path)"
VERSION_MIN=13.0
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
mkdir -p "$BUILD"
STAGE="$(mktemp -d "${TMPDIR:-/tmp}/klw-build.XXXXXX")"
# Compiler module caches can be hundreds of MB. Keep them out of Dropbox and
# remove only this script's newly-created, uniquely named scratch directory.
trap 'if [[ -d "$STAGE" && "${STAGE##*/}" == klw-build.* ]]; then /bin/rm -rf -- "$STAGE"; fi' EXIT
APP="$STAGE/KeymapLikeWindows.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Helpers" "$APP/Contents/Resources" "$APP/Contents/Library/LaunchAgents"
/usr/bin/xcrun swiftc -O -sdk "$SDK" -module-cache-path "$STAGE/icon-cache" "$ROOT/Resources/MakeIcon.swift" -o "$STAGE/make-icon"
"$STAGE/make-icon" "$ROOT/Resources/AppIcon.png" "$APP/Contents/Resources/AppIcon.icns"
SOURCES=("$ROOT/Sources/Models.swift" "$ROOT/Sources/Storage.swift" "$ROOT/Sources/Backend.swift" "$ROOT/Sources/Controller.swift" "$ROOT/Sources/TerminalHomeEnd.swift")
FRAMEWORKS=(-framework AppKit -framework Foundation -framework CoreGraphics -framework IOKit -framework SystemConfiguration -framework Carbon -framework ServiceManagement)
for arch in arm64 x86_64; do
    target="$arch-apple-macos$VERSION_MIN"
    mkdir -p "$STAGE/$arch"
    /usr/bin/xcrun clang -O2 -fobjc-arc -target "$target" -isysroot "$SDK" -c "$ROOT/Sources/Native.m" -o "$STAGE/$arch/Native.o"
    /usr/bin/xcrun swiftc -O -whole-module-optimization -swift-version 5 -target "$target" -sdk "$SDK" -module-cache-path "$STAGE/$arch/module-cache" -Xcc "-fmodules-cache-path=$STAGE/$arch/module-cache" -import-objc-header "$ROOT/Sources/Native.h" \
        "${SOURCES[@]}" "$ROOT/Sources/App.swift" "$ROOT/Sources/ModifierLayoutPicker.swift" "$ROOT/Sources/KeyTest.swift" "$ROOT/Sources/Agent.swift" "$ROOT/Sources/SlackHomeEnd.swift" \
        "$STAGE/$arch/Native.o" "${FRAMEWORKS[@]}" -framework SwiftUI -framework ApplicationServices -o "$STAGE/$arch/KeymapLikeWindows"
    /usr/bin/xcrun clang -O2 -fobjc-arc -target "$target" -isysroot "$SDK" "$ROOT/Sources/Audio.m" \
        -framework Foundation -framework AVFAudio -framework CoreAudio -framework AudioUnit -o "$STAGE/$arch/KeymapAudio"
    /usr/bin/xcrun clang -O2 -fobjc-arc -target "$target" -isysroot "$SDK" "$ROOT/Sources/Shortcut.m" \
        -framework AppKit -framework Carbon -o "$STAGE/$arch/KeymapShortcut"
done
for bin in KeymapLikeWindows KeymapAudio KeymapShortcut; do
    location=Helpers; [[ "$bin" == KeymapLikeWindows ]] && location=MacOS
    /usr/bin/lipo -create "$STAGE/arm64/$bin" "$STAGE/x86_64/$bin" -output "$APP/Contents/$location/$bin"
done
/usr/bin/install -m 644 "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
/usr/bin/install -m 644 "$ROOT/Resources/com.giyeoklee.keymaplikewindows.agent.plist" "$APP/Contents/Library/LaunchAgents/com.giyeoklee.keymaplikewindows.agent.plist"
# Test Keys starts fresh to read the current AppKit bindings. Its own application
# identity keeps Launch Services from treating it as the main window's process.
TESTER="$APP/Contents/Helpers/KeymapInputTest.app"
mkdir -p "$TESTER/Contents/MacOS"
/usr/bin/install -m 755 "$APP/Contents/MacOS/KeymapLikeWindows" "$TESTER/Contents/MacOS/KeymapInputTest"
/usr/bin/install -m 644 "$ROOT/Resources/TestKeysInfo.plist" "$TESTER/Contents/Info.plist"
for version_key in CFBundleShortVersionString CFBundleVersion; do
    version_value="$(/usr/libexec/PlistBuddy -c "Print :$version_key" "$APP/Contents/Info.plist")"
    /usr/libexec/PlistBuddy -c "Set :$version_key $version_value" "$TESTER/Contents/Info.plist"
done
if [[ "$SIGN_IDENTITY" == '-' ]]; then timestamp=(--timestamp=none); else timestamp=(--timestamp); fi
# Sign nested native helpers inside-out, then seal the entire app. No relaxed
# hardened-runtime entitlements or get-task-allow entitlement are requested.
/usr/bin/codesign --force --sign "$SIGN_IDENTITY" --options runtime "${timestamp[@]}" --identifier com.giyeoklee.keymaplikewindows.audio "$APP/Contents/Helpers/KeymapAudio"
/usr/bin/codesign --force --sign "$SIGN_IDENTITY" --options runtime "${timestamp[@]}" --identifier com.giyeoklee.keymaplikewindows.shortcut "$APP/Contents/Helpers/KeymapShortcut"
/usr/bin/codesign --force --sign "$SIGN_IDENTITY" --options runtime "${timestamp[@]}" "$TESTER"
/usr/bin/codesign --force --sign "$SIGN_IDENTITY" --options runtime "${timestamp[@]}" "$APP"
/usr/bin/codesign --verify --deep --strict --verbose=2 "$APP"
if [[ -e "$BUILD/KeymapLikeWindows.app" ]]; then /bin/mv "$BUILD/KeymapLikeWindows.app" "$STAGE/previous.app"; fi
if ! /bin/mv "$APP" "$BUILD/KeymapLikeWindows.app"; then
    if [[ -e "$STAGE/previous.app" ]]; then /bin/mv "$STAGE/previous.app" "$BUILD/KeymapLikeWindows.app"; fi
    exit 1
fi
printf 'Built: %s\n' "$BUILD/KeymapLikeWindows.app"
