# Working on FleetBar

The macOS app and the standalone agent share a small JSON protocol over pipes. Protocol changes should be covered by tests in both [FleetCore](../mac/Tests/FleetCoreTests/) and [the agent](../service/). The [agent guide](../service/README.md#use-the-agent-independently) describes the requests. The [mobile app](../app/README.md) has its own client for the same protocol, so check [its tests](../app/test/) too.

## Build on macOS

Use Xcode with Swift 6 or later and Go 1.26 or later. Run commands from the repository root. The release build targets macOS 14 on Apple silicon and Intel. The debug build targets your current architecture.

```sh
./mac/Scripts/build-app.sh --debug
open mac/dist/FleetBar.app
```

Run the app bundle when trying the UI. The packaging script embeds the helper, icon and license notices and signs the result locally.

## Tests

```sh
(cd service && go mod verify && go vet ./... && go test -race -count=1 ./...)
(cd mac && xcrun swift-format lint --strict -r Sources Tests)
(cd mac && FLEETBAR_AGENT="$PWD/dist/FleetBar.app/Contents/Helpers/fleetbar-agent" swift test)
```

The Swift package can also run without `FLEETBAR_AGENT`. That skips the real helper tests. The agent integration test uses a temporary home directory, so it has no configured speed test destination. Go’s transfer tests use a small local TLS fixture. The UI tests run in offscreen windows and need a graphical macOS session.

For Linux, run `go test ./...` and `go vet ./...` in `service/` on the target platform. The Linux tests cover the process counters and PID reuse. To test the full SSH flow, prepare a disposable Linux host with the agent installed for an unprivileged user. Configure the alias `fixture` in an isolated OpenSSH config. Include its own `IdentityFile` and a `UserKnownHostsFile` containing the verified host key. Set the config path in the environment when running the tests.

```sh
cd mac
FLEETBAR_AGENT="$PWD/dist/FleetBar.app/Contents/Helpers/fleetbar-agent" \
FLEETBAR_SSH_TEST_CONFIG="/absolute/path/to/fixture-config" \
swift test --filter realSSHReadsLinuxMetricsAndProcesses
```

Only that integration test uses the SSH fixture. It reads a sample, a local disk inventory and a process list. It never installs software or starts a speed test.

## Test the pairing

The phone and the Mac implement the same exchange in [pairing.dart](../app/lib/core/pairing.dart) and [Pairing.swift](../mac/Sources/FleetCore/Pairing.swift). Both unit suites check the same encrypted bytes. Change them together.

To run one against the other, use the disposable SSH fixture described above. The Mac test writes the code to a file and authorizes the phone on `fixture` without asking, so never point it at a real machine.

```sh
cd mac
FLEETBAR_PAIRING_CODE_FILE="/absolute/path/to/code" \
FLEETBAR_SSH_TEST_CONFIG="/absolute/path/to/fixture-config" \
swift test --filter realPhoneIsAuthorizedOnTheFixture
```

While it waits, run the phone side from `app/`, on any computer that can reach the Mac. You can also scan the same text as a QR code with the app.

```sh
flutter test test/pairing_test.dart --dart-define=PAIRING_CODE="$(cat /absolute/path/to/code)"
```

If the phone cannot connect, check that the macOS firewall allows incoming connections for FleetBar.

## Refresh the screenshots

The screenshot tests render the actual SwiftUI views with generated sample histories, process names and host labels. Use an empty output directory and review both color schemes before copying them into [images](images/).

```sh
out=$(mktemp -d)
(cd mac && FLEETBAR_RENDER_DIR="$out" swift test --filter 'renderReadme|renderCPUProcessesAndSettings|renderDiskDisclosure')
open "$out"
```

The overview and CPU detail are in `fleet-light.png` and `fleet-dark.png`. Review both themes for `disks-`, `disks-closed-`, `disks-panel-`, `processors-disks-`, `processes-` and `settings-`. Keep real hostnames, user names, SSH configuration and production samples out of issues and screenshots.

## Package locally

Build the signed APK first, on a computer with Flutter and the release key. The key is kept outside the repository. Losing it means that installed apps can no longer be updated, so keep a backup.

```sh
FLEETBAR_SIGNING="/absolute/path/to/key.properties" ./scripts/package-android.sh
```

Copy the APK to the same `dist/android` folder on the Mac and package everything there.

```sh
./scripts/package.sh
(cd dist/v0.1.0-beta.5 && shasum -a 256 -c SHA256SUMS)
```

The script reads the release version from the agent, checks it against `CFBundleShortVersionString` and produces a universal app ZIP, three agent archives, the APK and a SHA-256 manifest. It verifies the local signature again after extracting the ZIP. It does not publish to GitHub. Keep [third-party notices](../service/THIRD_PARTY_NOTICES.txt) in sync with the dependencies linked into the binaries.
