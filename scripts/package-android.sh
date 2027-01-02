#!/bin/bash
# Build the signed Android download. This script never publishes.
# Needs Flutter, ANDROID_HOME and FLEETBAR_SIGNING, the absolute path of a
# key.properties file with storeFile, storePassword, keyAlias and keyPassword.
set -euo pipefail
cd "$(dirname "$0")/.."
: "${ANDROID_HOME:?}" "${FLEETBAR_SIGNING:?}"
# Android only accepts updates signed with the same certificate.
certificate=6b5d27d3fdd0fca64a9006818c929f2f6fc6bcfe128613eb45604367ac00e2a8
version=$(sed -n 's/^const version = "\(.*\)"$/\1/p' service/main.go)
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[A-Za-z0-9.-]+)?$ ]]
grep -q "^version: ${version%%-*}+" app/pubspec.yaml
(cd app && flutter build apk --release)
apk=app/build/app/outputs/flutter-apk/app-release.apk
tools=$(find "$ANDROID_HOME/build-tools" -mindepth 1 -maxdepth 1 | sort -V | tail -1)
signer=$("$tools/apksigner" verify --print-certs "$apk" 2>/dev/null)
[[ "$signer" == *"SHA-256 digest: $certificate"* ]] || { echo "Signed with another key" >&2; exit 1; }
mkdir -p dist/android
cp "$apk" "dist/android/FleetBar-v$version-android.apk"
echo "$PWD/dist/android/FleetBar-v$version-android.apk"
