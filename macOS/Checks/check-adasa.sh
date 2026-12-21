#!/bin/bash
# يجري الفحص على مشروع Debug وملفات وهمية، ولا يفتح مكتبة المستخدم.
set -euo pipefail
cd "$(dirname "$0")/../.."
products="${1:?أدخل مسار مجلد Build/Products/Debug}"
products="$(cd "$products" && pwd)"
lib="$products/محاسبي.app/Contents/MacOS"
test -s "$lib/MahasibiMac.debug.dylib"
t="$(mktemp -d)"
trap 'find "$t" -depth -mindepth 1 -delete; rmdir "$t"' EXIT
python3 windows/Checks/fixture.py "$t"
compile(){
  xcrun swiftc -target "$(uname -m)-apple-macosx14.0" -parse-as-library -I "$products" -F "$products" \
    "$lib/MahasibiMac.debug.dylib" -Xlinker -rpath -Xlinker "$lib" -Xlinker -rpath -Xlinker "$products" \
    "macOS/Checks/$1.swift" -o "$t/$1"
}
compile AdasaRestore
"$t/AdasaRestore" "$t"/{valid,approved,damaged}.zip "$t/adasa.pdf"
dotnet run --project windows/AdasaChecks -- "$t"/{valid,approved,damaged}.zip "$t/adasa.pdf"
if [ -n "${2:-}" ]; then
  mkdir -p "$2"
  compile AdasaUI
  "$t/AdasaUI" "$2"
fi
