#!/bin/bash
set -eu
cd "$(dirname "$0")"
dir=$PWD
mkdir -p LedgerBuild
cd ../sync/workspace
go build -mod=readonly -trimpath -o "$dir/LedgerBuild/MacWorkspace" ./cmd/desktop
