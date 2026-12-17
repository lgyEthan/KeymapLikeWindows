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

verify_installer() {
    local package="$1" personal="$2" system="$3" expanded="$4"
    if [[ "${VERIFY_NOTARIZED_INSTALLERS:-0}" == 1 ]]; then
        /usr/sbin/pkgutil --check-signature "$package"
        /usr/sbin/spctl --assess --type install --verbose=4 "$package"
    fi
    /usr/sbin/pkgutil --expand-full "$package" "$expanded"
    local component="$expanded/KeymapLikeWindows.pkg"
    local app="$component/Payload/KeymapLikeWindows.app"
    local tester=Helpers/KeymapInputTest.app/Contents
    [[ "$(/usr/bin/xmllint --xpath 'string(/installer-gui-script/domains/@enable_currentUserHome)' "$expanded/Distribution")" == "$personal" ]]
    [[ "$(/usr/bin/xmllint --xpath 'string(/installer-gui-script/domains/@enable_localSystem)' "$expanded/Distribution")" == "$system" ]]
    [[ "$(/usr/bin/xmllint --xpath 'string(/installer-gui-script/domains/@enable_anywhere)' "$expanded/Distribution")" == false ]]
    [[ "$(/usr/bin/xmllint --xpath 'string(/pkg-info/@install-location)' "$component/PackageInfo")" == /Applications ]]
    /usr/bin/codesign --verify --deep --strict --verbose=2 "$app"
    for file in MacOS/KeymapLikeWindows Helpers/KeymapAudio "$tester/MacOS/KeymapInputTest"; do
        for architecture in arm64 x86_64; do
            /usr/bin/lipo "$app/Contents/$file" -verify_arch "$architecture"
        done
        if [[ -n "$expected_app" ]]; then
            /usr/bin/cmp "$expected_app/Contents/$file" "$app/Contents/$file"
        fi
    done
    /usr/bin/plutil -lint "$app/Contents/Info.plist" "$app/Contents/$tester/Info.plist" \
        "$app/Contents/Library/LaunchAgents/com.giyeoklee.keymaplikewindows.agent.plist"
    [[ "$(/usr/libexec/PlistBuddy -c 'Print :LSUIElement' "$app/Contents/$tester/Info.plist")" == true ]]
    [[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Contents/$tester/Info.plist")" == com.giyeoklee.keymaplikewindows.test-keys ]]
    /usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$app/Contents/Info.plist"
}

case "${1:-}" in
    create)
        app="${2:?App bundle required}"
        output="${3:?DMG path required}"
        build="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$app/Contents/Info.plist")"
        /bin/bash "$(dirname "$0")/pkg.sh" "$app" "$WORK/payload"
        [[ -s "$WORK/payload/Install Keymap Like Windows.pkg" ]]
        [[ -s "$WORK/payload/For All Users/Install Keymap Like Windows for All Users.pkg" ]]
        /usr/bin/hdiutil create -srcfolder "$WORK/payload" -volname "Keymap Like Windows $build" \
            -fs HFS+ -format UDZO "$output"
        ;;
    verify)
        image="${2:?DMG path required}"
        /usr/bin/hdiutil verify "$image"
        /bin/mkdir "$WORK/mount"
        /usr/bin/hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$WORK/mount" "$image"
        MOUNT="$WORK/mount"
        expected_app="${3:-}"
        [[ ! -e "$MOUNT/KeymapLikeWindows.app" && ! -L "$MOUNT/Applications" ]]
        verify_installer "$MOUNT/Install Keymap Like Windows.pkg" true false "$WORK/personal"
        verify_installer "$MOUNT/For All Users/Install Keymap Like Windows for All Users.pkg" false true "$WORK/system"
        ;;
    *) printf 'Usage: %s create APP FILE.dmg | verify FILE.dmg [APP]\n' "$0" >&2; exit 2 ;;
esac
