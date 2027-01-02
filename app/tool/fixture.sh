#!/bin/bash
# A disposable SSH host with the real agent, only reachable from this machine.
# Usage: tool/fixture.sh start | stop     Needs Docker and Go.
set -euo pipefail
name=fleetbar-fixture
case "${1:-}" in
stop) docker rm -f "$name" >/dev/null 2>&1 || true; exit ;;
start) ;;
*) echo "Usage: $0 start | stop" >&2; exit 2 ;;
esac
cd "$(dirname "$0")/../../service"
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
GOOS=linux GOARCH="$(go env GOARCH)" CGO_ENABLED=0 go build -trimpath -o "$stage/fleetbar-agent" .
cat > "$stage/Dockerfile" <<'DOCKER'
FROM alpine:3.23
RUN apk add --no-cache openssh-server && ssh-keygen -A \
 && adduser -D monitor && adduser -D empty \
 && sed -i 's/^monitor:!/monitor:*/; s/^empty:!/empty:*/' /etc/shadow \
 && printf 'PasswordAuthentication no\nKbdInteractiveAuthentication no\n' >> /etc/ssh/sshd_config
COPY --chown=monitor fleetbar-agent /home/monitor/.local/bin/fleetbar-agent
CMD ["/usr/sbin/sshd", "-D", "-e"]
DOCKER
docker build -q -t "$name" "$stage" >/dev/null
docker rm -f "$name" >/dev/null 2>&1 || true
docker run -d --name "$name" -p 127.0.0.1:2222:22 "$name" >/dev/null
echo "monitor@127.0.0.1:2222 has the agent. empty@127.0.0.1:2222 does not."
