#!/bin/bash
# Usage: bash make-dmg.sh /path/MahasibiMac.app /path/MahasibiMac.dmg
set -euo pipefail
app=$1
dest=$2
test -f "$app/Contents/Info.plist"
test ! -e "$dest"
codesign --verify --strict --deep "$app"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/content"
ditto "$app" "$work/content/MahasibiMac.app"
ln -s /Applications "$work/content/Applications"
hdiutil create -quiet -volname "محاسبي" -srcfolder "$work/content" -format UDZO -fs HFS+ "$work/MahasibiMac.dmg"
hdiutil verify "$work/MahasibiMac.dmg"
mv "$work/MahasibiMac.dmg" "$dest"
shasum -a 256 "$dest"
