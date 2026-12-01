#!/bin/bash
# Explicit developer-run release workflow. Credentials stay in Keychain;
# nothing is uploaded unless this script is deliberately invoked.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
if [[ $# != 2 || "$1" != 'Developer ID Application:'* || -z "$2" ]]; then
    printf '%s\n' 'Usage: bash scripts/release.sh "Developer ID Application: NAME (TEAMID)" NOTARY_KEYCHAIN_PROFILE' >&2; exit 2
fi
WORK="$(/usr/bin/mktemp -d "${TMPDIR:-/tmp}/klw-release.XXXXXX")"
trap '/bin/rm -rf "$WORK"' EXIT
SIGN_IDENTITY="$1" bash "$ROOT/scripts/build.sh" "$WORK"
APP="$WORK/KeymapLikeWindows.app"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
ZIP="$WORK/KeymapLikeWindows-$VERSION-notarize.zip"
/usr/bin/ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"
RESULT="$(/usr/bin/xcrun notarytool submit "$ZIP" --keychain-profile "$2" --wait --output-format json)"
printf '%s\n' "$RESULT"
STATUS="$(printf '%s' "$RESULT" | /usr/bin/plutil -extract status raw -o - -)"
[[ "$STATUS" == Accepted ]] || { printf '%s\n' 'Notarization not accepted; inspect the submission log before distributing.' >&2; exit 1; }
/usr/bin/xcrun stapler staple "$APP"
/usr/bin/xcrun stapler validate "$APP"
/usr/bin/codesign --verify --deep --strict --verbose=2 "$APP"
/usr/sbin/spctl --assess --type execute --verbose=4 "$APP"
DMG="KeymapLikeWindows-$VERSION-notarized.dmg"
/bin/bash "$ROOT/scripts/dmg.sh" create "$APP" "$WORK/$DMG"
/bin/bash "$ROOT/scripts/dmg.sh" verify "$WORK/$DMG" "$APP"
/bin/mkdir -p "$ROOT/build"
/bin/mv -f "$WORK/$DMG" "$ROOT/build/$DMG"
