#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$(/usr/bin/mktemp -d "${TMPDIR:-/tmp}/klw-package.XXXXXX")"
trap '/bin/rm -rf "$WORK"' EXIT
app="$WORK/KeymapLikeWindows.app"
version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$ROOT/Resources/Info.plist")"
dmg="KeymapLikeWindows-$version.dmg"
/bin/bash "$ROOT/scripts/build.sh" "$WORK"
/bin/bash "$ROOT/scripts/dmg.sh" create "$app" "$WORK/$dmg"
/bin/bash "$ROOT/scripts/dmg.sh" verify "$WORK/$dmg" "$app"
/bin/mkdir -p "$ROOT/build"
/bin/mv -f "$WORK/$dmg" "$ROOT/build/$dmg"
printf 'Packaged: %s\n' "$ROOT/build/$dmg"
