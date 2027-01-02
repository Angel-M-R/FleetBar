#!/bin/bash
# Full run on a booted emulator or simulator. Start tool/fixture.sh first.
# Usage: tool/e2e.sh DEVICE FIXTURE_HOST [FLUTTER_DRIVE_OPTIONS]
#   Android emulator: FIXTURE_HOST is 10.0.2.2    iOS Simulator: 127.0.0.1
# AUTHORIZE can replace the command that runs the generated line on the fixture.
set -euo pipefail
cd "$(dirname "$0")/.."
authorize=${AUTHORIZE:-docker exec -i -u monitor -e HOME=/home/monitor fleetbar-fixture sh}
flutter drive -d "$1" --driver test_driver/integration_test.dart --target integration_test/app_test.dart \
    --dart-define FIXTURE_HOST="$2" "${@:3}" 2>&1 | while IFS= read -r line; do
    printf '%s\n' "$line"
    if [[ "$line" == *FLEETBAR_INSTALL:* ]]; then
        printf '%s\n' "${line#*FLEETBAR_INSTALL:}" | $authorize
    fi
done
