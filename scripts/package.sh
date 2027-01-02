#!/bin/bash
# Build the public downloads locally on a Mac. This script never publishes.
set -euo pipefail
cd "$(dirname "$0")/.."
export MACOSX_DEPLOYMENT_TARGET=14.0 COPYFILE_DISABLE=1
./mac/Scripts/build-app.sh
app="$PWD/mac/dist/FleetBar.app"
helper="$app/Contents/Helpers/fleetbar-agent"
version=$("$helper" version)
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[A-Za-z0-9.-]+)?$ ]]
[[ "$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")" == "${version%%-*}" ]]
tag="v$version"
mkdir -p dist
stage=$(mktemp -d "$PWD/dist/.release.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
output="$stage/downloads"
mkdir "$output"
codesign --verify --deep --strict "$app"
ditto -c -k --norsrc --noextattr --keepParent "$app" "$output/FleetBar-$tag-universal.zip"
ditto -x -k "$output/FleetBar-$tag-universal.zip" "$stage/check"
codesign --verify --deep --strict "$stage/check/FleetBar.app"

for platform in darwin-universal linux-amd64 linux-arm64; do
    name="fleetbar-agent-$tag-$platform"
    dir="$stage/$name"
    mkdir "$dir"
    cp LICENSE service/{install.sh,THIRD_PARTY_NOTICES.txt,README.md} "$dir/"
    printf '%s\n' "$platform" > "$dir/platform.txt"
    if [[ "$platform" == darwin-universal ]]; then
        cp "$helper" "$dir/fleetbar-agent"
        codesign --verify --strict "$dir/fleetbar-agent"
    else
        (cd service && GOOS=linux GOARCH="${platform#linux-}" CGO_ENABLED=0 \
            go build -mod=readonly -trimpath -buildvcs=false -ldflags="-s -w" -o "$dir/fleetbar-agent" .)
    fi
    tar --uid 0 --gid 0 --uname root --gname root --no-xattrs --no-acls --no-fflags \
        -czf "$output/$name.tar.gz" -C "$stage" "$name"
done

# The APK comes from package-android.sh, maybe on another computer.
apk="dist/android/FleetBar-$tag-android.apk"
[[ -f "$apk" ]] || { echo "Missing $apk. Run scripts/package-android.sh first." >&2; exit 1; }
cp "$apk" "$output/"

(cd "$output" && shasum -a 256 *.zip *.tar.gz *.apk > SHA256SUMS && shasum -a 256 -c SHA256SUMS)
if [[ -e "dist/$tag" ]]; then mv "dist/$tag" "$stage/previous"; fi
mv "$output" "dist/$tag"
echo "Local packages in $PWD/dist/$tag"
