<p align="center">
  <img src="docs/images/icon.png" width="100" alt="">
</p>
<h1 align="center">FleetBar</h1>
<p align="center">
  <strong>See your Mac and your servers from the menu bar.</strong><br>
  Native macOS app · Direct SSH connections · MIT
</p>
<p align="center">
  <a href="https://github.com/Angel-M-R/FleetBar/releases/download/v0.1.0-beta.5/FleetBar-v0.1.0-beta.5-universal.zip"><strong>Download for Mac</strong></a> &nbsp;·&nbsp;
  <a href="https://github.com/Angel-M-R/FleetBar/releases/tag/v0.1.0-beta.5">Remote agents</a> &nbsp;·&nbsp;
  <a href="README.es.md">Español</a>
</p>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/fleet-dark.png">
  <img src="docs/images/fleet-light.png" width="100%" alt="FleetBar overview of five machines alongside a Linux build server with 16 logical CPU charts, memory, temperature, disk and live network traffic">
</picture>
<p align="center"><sub>Native FleetBar panels with demonstration data. The beta interface is in Spanish.</sub></p>

FleetBar shows your Mac immediately. Add a Linux server, a NAS or another Mac with an SSH alias. A small agent runs on each machine while you monitor it. There’s no account, central server or machine quota.

- **Spot a bottleneck.** Expand CPU for one chart per logical processor. Hover to compare the same instant across charts.
- **See what’s busy.** Open **Procesos** to rank up to ten processes by CPU or resident memory. Pause the list to read it. Ask one of your own processes to quit, always after a confirmation.
- **Check each drive.** Expand **Disco** to see a bar for each local volume. Usage and remaining space have independent warnings.
- **Watch traffic.** Check live download and upload rates. Optionally configure ping, packet loss and a manual throughput test.
- **Make it yours.** Use the gear to choose summary fields, rename hosts locally, drag the rows into your own order or pin one CPU percentage to the menu bar.

<details>
<summary>See a machine with multiple disks</summary>
<br>
<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/disks-dark.png">
    <img src="docs/images/disks-light.png" width="362" alt="Two volumes on sda, a separate NVMe drive and an unmounted disk with its capacity">
  </picture>
</p>

The summary shows your primary volume. In the detail view, **Principal** marks that same volume. Partitions can share a disk, and APFS volumes can share a pool of free space. FleetBar counts shared capacity once. **Sin montar** means only the size is known. FleetBar never mounts a drive.

Older agents still show the summary. Install the current one on each remote machine to enable the disk list.
</details>

<details>
<summary>See the process list and display settings</summary>
<br>
<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/processes-dark.png">
    <img src="docs/images/processes-light.png" width="46%" alt="Processes sorted by CPU with PID, memory and a button to close your own">
  </picture>
  &nbsp;
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/settings-dark.png">
    <img src="docs/images/settings-light.png" width="46%" alt="Metric checkboxes with a preview of the machine row">
  </picture>
</p>

The ⓧ button asks for confirmation and then asks the process to quit. If it stays open, you can force it with a second confirmation. The button only appears for processes of the account that runs the agent, and it needs the Beta 3 agent or later on each machine.
</details>

## Start on your Mac

1. Download [FleetBar 0.1.0 Beta 5 for macOS 14+](https://github.com/Angel-M-R/FleetBar/releases/download/v0.1.0-beta.5/FleetBar-v0.1.0-beta.5-universal.zip). The universal build includes the local agent for Apple silicon and Intel.
2. Unzip it, move `FleetBar.app` to Applications and open it. Click the waveform icon in the menu bar. **Este Mac** is ready to use.

> [!IMPORTANT]
> This pre-release is signed locally and has no Apple notarization. macOS may warn you or block the first launch. [Build from source](#build-from-source) if you prefer. [SHA-256 checksums](https://github.com/Angel-M-R/FleetBar/releases/download/v0.1.0-beta.5/SHA256SUMS) are available for every download.

## Add a remote host

**1. Check SSH from your Mac.** Use an alias you already trust, such as `studio`. Put the user and port in `~/.ssh/config`. Confirm the host key on first login and check that this command works without a prompt.

```sh
ssh -o BatchMode=yes -o StrictHostKeyChecking=yes studio uname -sm
```

**2. Choose the remote agent.** Download and extract the matching archive on your Mac.

| Output of `uname -sm` | Download |
| --- | --- |
| `Linux x86_64` | [Linux · AMD64](https://github.com/Angel-M-R/FleetBar/releases/download/v0.1.0-beta.5/fleetbar-agent-v0.1.0-beta.5-linux-amd64.tar.gz) |
| `Linux aarch64` or `Linux arm64` | [Linux · ARM64](https://github.com/Angel-M-R/FleetBar/releases/download/v0.1.0-beta.5/fleetbar-agent-v0.1.0-beta.5-linux-arm64.tar.gz) |
| `Darwin arm64` or `Darwin x86_64` | [macOS 14+ · Universal](https://github.com/Angel-M-R/FleetBar/releases/download/v0.1.0-beta.5/fleetbar-agent-v0.1.0-beta.5-darwin-universal.tar.gz) |

**3. Install from the extracted folder.** Replace `studio` with your SSH alias. The script installs a single executable under `~/.local/bin` on the remote machine. It needs no `sudo`.

```sh
./install.sh studio
```

**4. Open FleetBar → Equipos → Añadir.** Enter the alias as it appears in your SSH configuration. The shortcut for **Equipos** is ⌘N.

The [agent guide](service/README.md) includes sample SSH settings, network configuration, troubleshooting, upgrades and removal.

## What runs where

| Component | Role |
| --- | --- |
| [`mac/`](mac/) | SwiftUI and AppKit menu bar app. Keeps up to five minutes of chart samples in memory. |
| [`service/`](service/) | Go agent for Linux and macOS. Reports metrics over standard input and output, locally or through SSH. It opens no listening socket. |
| [`app/`](app/) | Flutter app for iOS and Android, in development. Runs the same agents over SSH from the phone. |

FleetBar reuses a session per monitored host. It polls about every five seconds while open and every ten seconds if a CPU is pinned with the panel closed. With no CPU pinned, closing the panel stops polling. An explicitly started speed test can finish in the background.

Process names and PIDs are requested only while viewing **Procesos**. Command-line arguments are excluded. Nothing is closed without your confirmation. Your system SSH client handles credentials. The app keeps aliases, display names and preferences on your Mac.

**Optional network tests are off by default.** Interface rates show current traffic in bytes per second. **Medir** measures throughput in Mbps to a LibreSpeed backend you configure. One click starts the test and can transfer up to **1 GiB** of payload per run. See [network settings and limits](service/README.md#choose-what-to-measure).

## iOS and Android

A mobile app is in development in [`app/`](app/). It reads the same agents directly over SSH with its own restricted key. An early [Android download](https://github.com/Angel-M-R/FleetBar/releases/download/v0.1.0-beta.5/FleetBar-v0.1.0-beta.5-android.apk) needs Android 7 or later. It is not on Google Play, so the phone asks you to allow installs from this source. There is no iOS download yet.

From Beta 6, you can copy your machines to the phone with a QR code. In the Mac app, open **Equipos → Añadir móvil**, scan the code with the phone and choose which machines it can see. See [what works and how to build it](app/README.md).

## Build from source

Use a Mac with Xcode, Swift 6 or newer and Go 1.26 or newer. Select Xcode as your active developer directory.

```sh
git clone https://github.com/Angel-M-R/FleetBar.git
cd FleetBar
./mac/Scripts/build-app.sh
open mac/dist/FleetBar.app
```

From this checkout, `./service/install.sh studio` builds or selects the right agent for your SSH host. To run the tests, build the app first and use the following commands.

```sh
(cd service && go vet ./... && go test -race ./...)
(cd mac && FLEETBAR_AGENT="$PWD/dist/FleetBar.app/Contents/Helpers/fleetbar-agent" swift test)
```

Use `./scripts/package.sh` to generate the universal app, remote archives and checksums locally. [Development notes](docs/development.md) cover integration tests and screenshot generation.

## License

[MIT](LICENSE) © 2026 Angel-M-R. See the [third-party notices](service/THIRD_PARTY_NOTICES.txt) for bundled dependencies.
