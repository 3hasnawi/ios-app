set -eu
cd "$(dirname "$0")"
dotnet publish MacEngine/Engine/MacLedger.csproj -c Release -r osx-arm64 --self-contained true -p:DebugType=None -p:PublishSingleFile=true -o LedgerBuild
