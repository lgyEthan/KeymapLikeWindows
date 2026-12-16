#!/bin/bash
# Explicit developer-run release workflow. Credentials stay in Keychain;
# nothing is uploaded unless this script is deliberately invoked.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
if [[ $# -lt 2 || $# -gt 3 || "$1" != 'Developer ID Application:'* || -z "$2" ]]; then
    printf '%s\n' 'Usage: bash scripts/release.sh "Developer ID Application: NAME (TEAMID)" NOTARY_KEYCHAIN_PROFILE ["Developer ID Installer: NAME (TEAMID)"]' >&2; exit 2
fi
installer_identity="${3:-Developer ID Installer:${1#Developer ID Application:}}"
[[ "$installer_identity" == 'Developer ID Installer:'* ]]
WORK="$(/usr/bin/mktemp -d "${TMPDIR:-/tmp}/klw-release.XXXXXX")"
trap '/bin/rm -rf "$WORK"' EXIT
SIGN_IDENTITY="$1" bash "$ROOT/scripts/build.sh" "$WORK"
APP="$WORK/KeymapLikeWindows.app"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
DMG="KeymapLikeWindows-$VERSION-notarized.dmg"
IMAGE="$WORK/$DMG"
INSTALLER_IDENTITY="$installer_identity" /bin/bash "$ROOT/scripts/dmg.sh" create "$APP" "$IMAGE"
/usr/bin/codesign --sign "$1" --timestamp --identifier com.giyeoklee.keymaplikewindows.distribution "$IMAGE"
SUBMISSION="$(/usr/bin/xcrun notarytool submit "$IMAGE" --keychain-profile "$2" --output-format json)"
printf '%s\n' "$SUBMISSION"
SUBMISSION_ID="$(printf '%s' "$SUBMISSION" | /usr/bin/plutil -extract id raw -o - -)"
RESULT="$(/usr/bin/xcrun notarytool wait "$SUBMISSION_ID" --keychain-profile "$2" --output-format json)"
printf '%s\n' "$RESULT"
STATUS="$(printf '%s' "$RESULT" | /usr/bin/plutil -extract status raw -o - -)"
[[ "$STATUS" == Accepted ]] || { printf '%s\n' 'Notarization not accepted; inspect the submission log before distributing.' >&2; exit 1; }
/usr/bin/xcrun stapler staple "$IMAGE"
/usr/bin/xcrun stapler validate "$IMAGE"
/usr/bin/codesign --verify --verbose=2 "$IMAGE"
/usr/sbin/spctl --assess --type open --context context:primary-signature --verbose=4 "$IMAGE"
VERIFY_NOTARIZED_INSTALLERS=1 /bin/bash "$ROOT/scripts/dmg.sh" verify "$IMAGE" "$APP"
/bin/mkdir -p "$ROOT/build"
/bin/mv -f "$IMAGE" "$ROOT/build/$DMG"
