set -eu
cd "$(dirname "$0")"
dotnet publish MacEngine/Engine/MacLedger.csproj -c Release -r osx-arm64 --self-contained true -p:DebugType=None -p:PublishSingleFile=true -o LedgerBuild
# Xcode signs these native PDF dependencies separately from the single-file helper.
for lib in libHarfBuzzSharp.dylib libSkiaSharp.dylib; do
    cp "MacEngine/Engine/bin/Release/net10.0/osx-arm64/$lib" "LedgerBuild/$lib"
done
