#!/bin/bash
set -euo pipefail

WORK="$(/usr/bin/mktemp -d "${TMPDIR:-/tmp}/klw-dmg.XXXXXX")"
MOUNT=""
cleanup() {
    if [[ -n "$MOUNT" ]]; then
        /usr/bin/hdiutil detach "$MOUNT" || return
    fi
    /bin/rm -rf "$WORK"
}
trap cleanup EXIT

case "${1:-}" in
    create)
        app="${2:?App bundle required}"
        output="${3:?DMG path required}"
        build="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$app/Contents/Info.plist")"
        /bin/mkdir "$WORK/payload"
        /usr/bin/ditto "$app" "$WORK/payload/KeymapLikeWindows.app"
        /bin/ln -s /Applications "$WORK/payload/Applications"
        /usr/bin/hdiutil create -srcfolder "$WORK/payload" -volname "Keymap Like Windows $build" \
            -fs HFS+ -format UDZO "$output"
        ;;
    verify)
        image="${2:?DMG path required}"
        /usr/bin/hdiutil verify "$image"
        /bin/mkdir "$WORK/mount"
        /usr/bin/hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$WORK/mount" "$image"
        MOUNT="$WORK/mount"
        app="$MOUNT/KeymapLikeWindows.app"
        [[ -L "$MOUNT/Applications" && "$(/usr/bin/readlink "$MOUNT/Applications")" == /Applications ]]
        /usr/bin/codesign --verify --deep --strict --verbose=2 "$app"
        tester=Helpers/KeymapInputTest.app/Contents
        for file in MacOS/KeymapLikeWindows Helpers/KeymapAudio Helpers/KeymapShortcut "$tester/MacOS/KeymapInputTest"; do
            for arch in arm64 x86_64; do
                /usr/bin/lipo "$app/Contents/$file" -verify_arch "$arch"
            done
            if [[ $# -ge 3 ]]; then /usr/bin/cmp "$3/Contents/$file" "$app/Contents/$file"; fi
        done
        /usr/bin/plutil -lint "$app/Contents/Info.plist" \
            "$app/Contents/$tester/Info.plist" \
            "$app/Contents/Library/LaunchAgents/com.giyeoklee.keymaplikewindows.agent.plist"
        [[ "$(/usr/libexec/PlistBuddy -c 'Print :LSUIElement' "$app/Contents/$tester/Info.plist")" == true ]]
        [[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Contents/$tester/Info.plist")" == com.giyeoklee.keymaplikewindows.test-keys ]]
        /usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$app/Contents/Info.plist"
        ;;
    *) printf 'Usage: %s create APP FILE.dmg | verify FILE.dmg [APP]\n' "$0" >&2; exit 2 ;;
esac
