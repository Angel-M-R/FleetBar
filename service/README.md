# FleetBar agent

This is the small Go executable bundled with [FleetBar](https://github.com/Angel-M-R/FleetBar). You can also use it on its own. It reads metrics under the current user account and can end that user’s processes on request. It needs no root privileges, API key, database, open inbound port beyond SSH, or background service.

[Instalación en español](https://github.com/Angel-M-R/FleetBar/blob/main/README.es.md) · [Download packages](https://github.com/Angel-M-R/FleetBar/releases/tag/v0.1.0-beta.5)

## Connect another machine

1. On your Mac, set up an SSH alias, e.g. `studio`. Verify its host key on first login and run `ssh -o BatchMode=yes -o StrictHostKeyChecking=yes studio uname -sm`. The alias must work without a prompt. FleetBar uses the system SSH client, so keys available only in your terminal session may need to be added to your usual SSH agent.
2. Use the archive matching the **remote** machine. Choose `linux-amd64` for Linux x86_64, `linux-arm64` for Linux aarch64 and `darwin-universal` for macOS 14+ on Apple silicon or Intel. Extract it on the Mac.
3. From the extracted directory, run the following commands on your Mac.

```sh
./install.sh studio
ssh studio '~/.local/bin/fleetbar-agent sample'
```

4. In FleetBar, open **Equipos**, enter `studio` and click **Añadir**.

The installer checks the OS, verifies the transfer with SHA-256 and runs `version` before replacing `~/.local/bin/fleetbar-agent`. It leaves local configuration intact. Run it again to upgrade, then quit and reopen FleetBar. If you have the source tree, `./service/install.sh studio` builds the Linux agent locally with Go or uses the Mac helper built by `./mac/Scripts/build-app.sh`.

### SSH configuration

Use a name of 1–128 ASCII letters, digits, dots, underscores or hyphens starting with a letter or digit. Put username, hostname, port and identity in `~/.ssh/config`. For example, replace the values below with your own.

```sshconfig
Host studio
    HostName studio.example.com
    User monitor
    IdentityFile ~/.ssh/id_ed25519
    IdentitiesOnly yes
```

A normal SSH account with a POSIX shell and a writable home directory is sufficient. Choose an account with only the permissions needed to read the metrics you care about. The installer uses `uname`, `sh`, `mktemp` and `sha256sum` or `shasum`. The app disables interactive login, SSH forwarding and automatic host key updates. Shell startup scripts must keep stdout quiet for noninteractive sessions.

## Choose what to measure

The file `~/.config/fleetbar/agent.json` is optional. Set it on the **monitored machine**, including the Mac for its local helper. Each field can be omitted. Here is a Linux example with placeholders for both network destinations.

```json
{
  "volume": "/",
  "interface": "eth0",
  "ping": "192.0.2.1",
  "speedTestURL": "https://speed.example.com/backend/"
}
```

Replace the example addresses or omit those keys. Save valid JSON without comments or unknown keys, up to 16 KiB. Restart FleetBar after editing the file to start a new session.

| Field | When omitted | When set |
| --- | --- | --- |
| `volume` | Filesystem containing the user’s home | Existing absolute path on the filesystem of interest |
| `interface` | Interface of the default IPv4 route. Without one, the interface with most cumulative traffic after filtering loopback and common container adapters | Exact device name, e.g. `en0` or `eth0` |
| `ping` | Disabled | Three ICMP probes to the IPv4 address approximately every 30 seconds during polling. Requires `/sbin/ping` on macOS or `/bin/ping` on Linux |
| `speedTestURL` | Disabled | HTTPS directory of a [LibreSpeed](https://github.com/librespeed/speedtest) PHP backend you have permission to use |

**Traffic counters** measure current bytes sent and received per second on one interface. They include local transfers and SSH. Missing counters or a reset can produce a gap in the chart. Select the interface explicitly on machines with VPNs, bridges or multiple uplinks.

**Medir** runs a manual throughput test from that host to the configured endpoint. Your server needs `garbage.php` and `empty.php`, a valid HTTPS certificate and support for 2 MiB POST requests. Redirects, credentials in the URL, query parameters and fragments are unsupported. The agent uses a warm-up, up to four concurrent streams and at most ten seconds per direction. The budget includes warm-up and is capped at 512 MiB down plus 512 MiB up. Transport overhead is extra. This can temporarily saturate the connection. Payloads are streamed without saving a large file. The last result and one-minute cooldown are stored under `~/.local/state/fleetbar/` on the measured host.

## Use the agent independently

```sh
./fleetbar-agent version
./fleetbar-agent sample
./fleetbar-agent stdio
```

`sample` takes one reading and exits. `stdio` reads newline-delimited JSON. Keep stdin open until the corresponding reply arrives. Closing the pipe cancels work and ends the session. For an interactive sample, type one line and press Return.

```json
{"v":1,"id":1,"op":"sample"}
```

Every request uses protocol `v` 1, a nonzero unsigned 32-bit `id` and one `op`. A response echoes `v` and `id` with either `result` or `error`. Responses to different operations can arrive out of order. Use a distinct ID for each pending request. Only one request per operation can run at once.

| Operation | Result |
| --- | --- |
| `sample` | OS, CPU with per-logical-processor percentages, memory, primary disk, network, `processesSupported` and `disksSupported`. Unsupported readings are null. |
| `disks` | On-demand local `volumes`, `unmounted` disks and a `partial` flag. Only request this operation when `disksSupported` is true. |
| `processes` | `byCpu` and `byMemory` rankings with up to ten entries each, containing PID, executable name, CPU percentage and resident bytes. Processes that the agent can end include a `token`, and `endRequested` once they were asked to quit. |
| `endProcess` | Asks one listed process to quit. Returns `sent`. See [End a process](#end-a-process). |
| `speedTest` | Manual test result with date, throughput in Mbps, bytes and duration. Returns `disabled` until configured. |

The protocol takes no paths, URLs or shell commands. Requests with unknown fields end the session. For privacy, process arguments and environment variables are excluded. CPU usage for one fully busy logical processor is 100% in the process list. Linux uses two snapshots of `/proc` about a second apart. macOS uses `ps` and its CPU time weighting. Process visibility depends on the account and OS. CPU temperatures show the hottest processor sensor on Linux and Apple silicon, and the processor proximity sensor on Intel Macs. On Linux, only processor sensors count, never the board, graphics card or disk. Memory in use on macOS adds app, wired and compressed memory, like Activity Monitor. On Linux, it is the total minus `MemAvailable`. Virtual machines and some physical hosts expose no compatible temperature sensor.

## End a process

```json
{"v":1,"id":3,"op":"endProcess","pid":4242,"token":"TOKEN_FROM_THE_LIST"}
```

Without `force`, the agent sends `SIGTERM`. `{"result":{"sent":true}}` means the signal was sent, not that the process has exited, so read `processes` again. Add `"force":true` to send `SIGKILL`. The agent only accepts it for a process that was already asked to quit in the same session.

The token seals the PID with the start time and name of the process, and it is only valid in the current session. The agent checks it again right before the signal. A process that exited, a PID reused by another process or any other token returns `changed`. On Linux 5.4 or later, the agent holds a handle to the process during that check, so the PID cannot change hands before the signal. macOS offers no such handle, which leaves a gap of microseconds.

Processes of other users, the agent itself and the process that started it are listed without a token. An agent running as root lists none with a token. Forcing without asking first returns `notRequested`, and `protected` means that the process is one of those or that the system denied the signal. A request without a PID or token is invalid and ends the session.

Anyone who can run the agent over SSH can end that account’s processes, including with a key restricted to the agent. Use a dedicated account if a client should only read metrics. Clients must ask for confirmation.

## Disk readings

The `volume` setting selects the primary filesystem shown in the summary. Expand **Disco** to request the other local volumes. FleetBar refreshes that list about every 15 seconds while it is open. An older agent still provides the summary. Run the new package’s `install.sh` again for each remote host, then reopen the panel.

Send `{"v":1,"id":2,"op":"disks"}` over the existing pipe. Each mounted volume has an `id`, a short `name`, a `primary` flag, a physical `disk` when known, and `totalBytes`, `availableBytes` and `reservedBytes`. Subtract available and reserved bytes from total bytes to get used bytes. A drive without mounted volumes has only `disk` and `totalBytes`. Each list has a limit of 32 entries. A partial reply can also mean a drive disappeared during the scan.

On Linux, FleetBar reads `/proc/self/mountinfo` and lists each filesystem once, even if it has several bind mounts. When `lsblk` is on the agent’s `PATH`, FleetBar also uses it to show device names and unmounted disks and to **identify and exclude mappings backed by disk images**. Without `lsblk`, mounted filesystems still appear, but the agent may be unable to recognize an image behind a mapped device.

On macOS, FleetBar uses `diskutil` to match volumes to physical stores, including custom mount points. APFS volumes sharing capacity appear once. Both platforms exclude network shares and system helper volumes. The protocol accepts no paths and never mounts a drive.

Closing the disk list cancels the last reader. A client can send `{"v":1,"id":2,"op":"cancelDisks"}` with the original scan ID. This is a one-way signal. The scan still produces a single reply, which the client should discard. Other operations continue on the same connection.

## Troubleshooting and removal

- **Offline** — Run `ssh -T -o BatchMode=yes -o StrictHostKeyChecking=yes studio 'exec "$HOME/.local/bin/fleetbar-agent" sample'`. Expect one JSON line. Check the alias, identity, host key, executable permission and configuration if the command fails.
- **Missing temperature or ping** — Check sensor access or the configured ping executable and destination on the monitored host. A dash means no valid sample.
- **HTTP 413** — The speed test backend or its proxy rejects the upload size. Check its request body limit.
- **Remove a host** — Choose **Equipos → Quitar**. To uninstall the executable, remove `~/.local/bin/fleetbar-agent` on that host. Optional settings and last results remain in the two directories documented above.

## Build and test

From the source repository with Go 1.26 or newer, run the following in `service/`. Native macOS builds require cgo and Xcode command line tools for the SMC sensor.

```sh
go mod verify
go test ./...
go vet ./...
go build -trimpath -o fleetbar-agent .
./fleetbar-agent sample
```

FleetBar is MIT licensed. See [LICENSE](https://github.com/Angel-M-R/FleetBar/blob/main/LICENSE) and [third-party notices](THIRD_PARTY_NOTICES.txt).
