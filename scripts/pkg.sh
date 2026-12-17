#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
app="${1:?App bundle required}"
output="${2:?Output directory required}"
WORK="$(/usr/bin/mktemp -d "${TMPDIR:-/tmp}/klw-pkg.XXXXXX")"
trap '/bin/rm -rf "$WORK"' EXIT

version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
/bin/mkdir "$WORK/payload"
/usr/bin/ditto "$app" "$WORK/payload/KeymapLikeWindows.app"

# Keep the destination fixed and replace old bundles in full, including removed helpers.
cat > "$WORK/components.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
    <array>
        <dict>
            <key>RootRelativeBundlePath</key><string>KeymapLikeWindows.app</string>
            <key>BundleHasStrictIdentifier</key><true/>
            <key>BundleIsRelocatable</key><false/>
            <key>BundleIsVersionChecked</key><true/>
            <key>BundleOverwriteAction</key><string>upgrade</string>
        </dict>
    </array>
</plist>
PLIST

/usr/bin/pkgbuild --root "$WORK/payload" --install-location /Applications \
    --component-plist "$WORK/components.plist" --identifier com.giyeoklee.keymaplikewindows.pkg \
    --version "$version" "$WORK/KeymapLikeWindows.pkg"

# Bash 3.2 on macOS treats an empty array as unset under nounset.
productbuild=(/usr/bin/productbuild)
if [[ -n "${INSTALLER_IDENTITY:-}" ]]; then
    productbuild+=(--sign "$INSTALLER_IDENTITY" --timestamp)
fi

make_installer() {
    local title="$1" personal="$2" system="$3" destination="$4"
    /usr/bin/sed -e "s/@TITLE@/$title/g" -e "s/@VERSION@/$version/g" \
        -e "s/@PERSONAL@/$personal/g" -e "s/@SYSTEM@/$system/g" \
        "$ROOT/Resources/InstallerDistribution.xml" > "$WORK/Distribution.xml"
    "${productbuild[@]}" --distribution "$WORK/Distribution.xml" \
        --package-path "$WORK" "$destination"
    [[ -s "$destination" ]]
}

/bin/mkdir -p "$output/For All Users"
make_installer 'Keymap Like Windows (My Account)' true false "$output/Install Keymap Like Windows.pkg"
make_installer 'Keymap Like Windows (All Users)' false true "$output/For All Users/Install Keymap Like Windows for All Users.pkg"
