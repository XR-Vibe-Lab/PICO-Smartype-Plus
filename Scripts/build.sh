#!/bin/zsh
set -euo pipefail

root=${0:A:h:h}
info="$root/Resources/Info.plist"
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$info")
bundle_id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$info")
output="$root/dist"
archive="$output/PICO-Smartype-Plus-$version-macOS.zip"
work=$(mktemp -d "${TMPDIR:-/tmp}/pico-smartype-build.XXXXXX")
app="$work/PICO Smartype+.app"
trap 'rm -rf "$work"' EXIT

rm -f "$archive" "$output/SHA256SUMS.txt"
mkdir -p "$output"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$info" "$app/Contents/Info.plist"
cp "$root/Resources/SmartypeViolet.icns" "$app/Contents/Resources/SmartypeViolet.icns"

swiftc "$root"/Sources/*.swift -o "$app/Contents/MacOS/PICOSmartypePlus"
xattr -cr "$app"
codesign --force --deep --sign - --identifier "$bundle_id" "$app"
codesign --verify --deep --strict --verbose=2 "$app"

(
    cd "$work"
    /usr/bin/zip -qry -X "$archive" "${app:t}"
)
unzip -t "$archive"
mkdir -p "$work/extracted"
unzip -q "$archive" -d "$work/extracted"
codesign --verify --deep --strict --verbose=2 "$work/extracted/${app:t}"
(
    cd "$output"
    shasum -a 256 "${archive:t}" > SHA256SUMS.txt
)

print "Archive: $archive"
