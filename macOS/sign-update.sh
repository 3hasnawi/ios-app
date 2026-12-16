#!/bin/bash
# bash sign-update.sh /path/to/MahasibiMac.dmg /path/to/DerivedData
# Writes a signed appcast locally. Nothing is uploaded.
set -euo pipefail
root=$(cd "$(dirname "$0")" && pwd)
dmg=${1:?Pass a final MahasibiMac.dmg}
bin=${2:?Pass the Xcode derived data directory}/SourcePackages/artifacts/sparkle/Sparkle/bin
id=com.example.SalaryApp.mac
test "$(basename "$dmg")" = MahasibiMac.dmg
test -x "$bin/sign_update"
tmp=$(mktemp -d)
mount="$tmp/disk"
mkdir "$mount"
cleanup() {
    if [[ -n "${attached:-}" ]]; then hdiutil detach -quiet "$mount" || return 1; fi
    rm -f "$tmp/appcast.xml" "$tmp/rights"
    rmdir "$mount" "$tmp"
}
trap cleanup EXIT
hdiutil attach -quiet -readonly -nobrowse -mountpoint "$mount" "$dmg"
attached=yes
app="$mount/محاسبي.app"
codesign --verify --strict --deep "$app"
bash "$(dirname "$0")/check-launch.sh" "$app"
codesign -d --entitlements - --xml "$app" >"$tmp/rights" 2>/dev/null
test -d "$app/Contents/Frameworks/Sparkle.framework/Versions/B/XPCServices/Installer.xpc"
info() { plutil -extract "$1" raw "$app/Contents/Info.plist"; }
test "$(info CFBundleIdentifier)" = "$id"
test "$(info SUPublicEDKey)" = "$("$bin/generate_keys" --account "$id" -p)"
version=$(info CFBundleShortVersionString)
build=$(info CFBundleVersion)
minimum=$(info LSMinimumSystemVersion)
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$build" =~ ^[1-9][0-9]*$ && "$minimum" =~ ^[0-9]+(\.[0-9]+){1,2}$ ]]
python3 - "$app/Contents/Info.plist" "$tmp/rights" "$root" <<'PY'
import pathlib, plistlib, sys, xml.etree.ElementTree as ET
app, rights, root = map(pathlib.Path, sys.argv[1:])
for source, expected in [(app, 'UpdateInfo.plist'), (rights, 'Mahasibi.entitlements')]:
    actual = plistlib.loads(source.read_bytes())
    for k,v in plistlib.loads((root / expected).read_bytes()).items():
        if actual.get(k) != v:
            sys.exit('Incorrect release setting ' + k)
old = ET.parse(root / 'updates/appcast.xml').findtext('./channel/item/{*}version', '30')
if int(plistlib.loads(app.read_bytes())['CFBundleVersion']) <= int(old):
    sys.exit('Increase CURRENT_PROJECT_VERSION before creating a new update.')
PY
sig=$("$bin/sign_update" --account "$id" -p "$dmg")
"$bin/sign_update" --account "$id" --verify "$dmg" "$sig"
cat >"$tmp/appcast.xml" <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>محاسبي</title>
    <sparkle:bundleIdentifier>$id</sparkle:bundleIdentifier>
    <item>
      <title>محاسبي $version</title>
      <sparkle:version>$build</sparkle:version>
      <sparkle:shortVersionString>$version</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>$minimum</sparkle:minimumSystemVersion>
      <enclosure url="https://github.com/3hasnawi/ios-app/releases/download/macos-v$version/MahasibiMac.dmg" sparkle:edSignature="$sig" length="$(stat -f%z "$dmg")" type="application/octet-stream"/>
    </item>
  </channel>
</rss>
XML
"$bin/sign_update" --account "$id" "$tmp/appcast.xml"
"$bin/sign_update" --account "$id" --verify "$tmp/appcast.xml"
mv "$tmp/appcast.xml" "$root/updates/appcast.xml"
shasum -a 256 "$dmg"
