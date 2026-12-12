set -eu
cd "$(dirname "$0")"
export MACOSX_DEPLOYMENT_TARGET=14.0
dir="$PWD"
cd ../../sync/workspace
CGO_ENABLED=1 go build -trimpath -buildmode=c-archive -o "$dir/libPayrollWiFi.a" "$dir/main.go"
