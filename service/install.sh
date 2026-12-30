#!/bin/bash
# Run from the Mac, in a release archive or the source checkout.
set -euo pipefail
export LC_ALL=C
if [[ $# != 1 || ! "$1" =~ ^[a-zA-Z0-9][a-zA-Z0-9._-]{0,127}$ ]]; then
    echo "Usage: $0 SSH_ALIAS  (configure user, port and key in ~/.ssh/config)" >&2
    exit 2
fi
alias_name=$1
cd "$(dirname "$0")"
connect() {
    ssh -T -o BatchMode=yes -o StrictHostKeyChecking=yes -o ConnectTimeout=8 \
        -o ConnectionAttempts=1 -o ForwardAgent=no -o ForwardX11=no -o ClearAllForwardings=yes \
        -o ControlPath=none -o PermitLocalCommand=no -o RemoteCommand=none -o UpdateHostKeys=no \
        -- "$alias_name" "$@"
}
system=$(connect 'uname -sm' </dev/null)
case "$system" in
    "Linux x86_64"|"Linux amd64") platform=linux-amd64 ;;
    "Linux aarch64"|"Linux arm64") platform=linux-arm64 ;;
    "Darwin arm64"|"Darwin x86_64") platform=darwin-universal ;;
    *) echo "Unsupported platform or unexpected shell output. Check 'ssh $alias_name uname -sm'." >&2; exit 1 ;;
esac
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT

if [[ -f platform.txt ]]; then
    if [[ "$(cat platform.txt)" != "$platform" ]]; then
        echo "This host needs the $platform archive." >&2
        exit 1
    fi
    binary=./fleetbar-agent
elif [[ "$platform" == darwin-universal ]]; then
    binary=../mac/dist/FleetBar.app/Contents/Helpers/fleetbar-agent
    if [[ ! -x "$binary" ]]; then
        echo "Build the Mac app with ./mac/Scripts/build-app.sh first." >&2
        exit 1
    fi
else
    binary="$stage/fleetbar-agent"
    GOOS=linux GOARCH="${platform#linux-}" CGO_ENABLED=0 \
        go build -mod=readonly -trimpath -buildvcs=false -ldflags="-s -w" -o "$binary" .
fi
digest=$(shasum -a 256 "$binary" | cut -d' ' -f1)
[[ "$digest" =~ ^[0-9a-f]{64}$ ]] || exit 1

# Pass the binary over stdin. Only a locally computed hex digest is inserted
# into the command. Validate the staged executable before replacing the old one.
remote=$(cat <<'REMOTE'
set -eu
umask 077
dir="$HOME/.local/bin"
target="$dir/fleetbar-agent"
mkdir -p "$dir"
test ! -d "$target"
file=$(mktemp "$dir/.fleetbar-agent.XXXXXXXX")
trap "rm -f -- \"\$file\"" EXIT
cat > "$file"
if command -v sha256sum >/dev/null 2>&1; then
    actual=$(sha256sum < "$file")
else
    actual=$(shasum -a 256 < "$file")
fi
if [ "${actual%% *}" != "$1" ]; then
    echo "Transfer checksum mismatch" >&2
    exit 1
fi
chmod 700 "$file"
"$file" version
mv -f "$file" "$target"
REMOTE
)
version=$(connect "sh -c '$remote' fleetbar-install $digest" < "$binary")
echo "Installed FleetBar agent $version on $alias_name ($platform). Add $alias_name in FleetBar → Equipos."
