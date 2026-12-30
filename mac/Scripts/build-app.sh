#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mode=release
if [[ "$#" -gt 0 ]]; then
    [[ "$#" -eq 1 && "$1" == "--debug" ]] || { echo "Usage: $0 [--debug]" >&2; exit 2; }
    mode=debug
fi
export MACOSX_DEPLOYMENT_TARGET=14.0
if [[ "$mode" == release ]]; then
    swift build -c release -j 4 --product FleetBar --arch arm64 --arch x86_64 -debug-info-format none
else
    swift build -c debug -j 4 --product FleetBar
fi
bin=$(swift build -c "$mode" --show-bin-path)
mkdir -p dist
stage=$(mktemp -d "$PWD/.build/package.XXXXXX")
trap 'rm -rf "$stage"' EXIT
app="$stage/FleetBar.app"
icons="$stage/FleetBar.iconset"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Helpers" "$app/Contents/Resources" "$icons"
cp "$bin/FleetBar" "$app/Contents/MacOS/"
helper="$app/Contents/Helpers/fleetbar-agent"
build_helper() {
    (cd ../service && CGO_ENABLED=1 GOOS=darwin GOARCH="$1" \
        CGO_CFLAGS="-O2 -mmacosx-version-min=14.0" CGO_LDFLAGS="-mmacosx-version-min=14.0" \
        go build -mod=readonly -trimpath -buildvcs=false -ldflags="-s -w" -o "$2" .)
}
if [[ "$mode" == release ]]; then
    build_helper arm64 "$stage/arm64"
    build_helper amd64 "$stage/amd64"
    xcrun lipo -create "$stage/arm64" "$stage/amd64" -output "$helper"
    for arch in arm64 x86_64; do
        xcrun lipo "$helper" -verify_arch "$arch"
        xcrun lipo "$app/Contents/MacOS/FleetBar" -verify_arch "$arch"
    done
else
    build_helper "$(go env GOARCH)" "$helper"
fi
cp ../LICENSE ../service/THIRD_PARTY_NOTICES.txt "$app/Contents/Resources/"
cp Resources/Info.plist "$app/Contents/"
plutil -lint "$app/Contents/Info.plist"
swift Scripts/icon.swift Resources/Icon.svg "$icons"
iconutil -c icns -o "$app/Contents/Resources/FleetBar.icns" "$icons"
codesign --force --sign - --timestamp=none "$helper"
codesign --force --sign - --timestamp=none "$app"
codesign --verify --deep --strict "$app"
if [[ -e dist/FleetBar.app ]]; then
    mv dist/FleetBar.app "$stage/previous.app"
fi
mv "$app" dist/FleetBar.app
echo "$PWD/dist/FleetBar.app"
