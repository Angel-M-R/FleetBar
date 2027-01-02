# FleetBar for iOS and Android

An early version of the mobile app, built with Flutter. The [releases](https://github.com/Angel-M-R/FleetBar/releases) include an APK for Android 7 or later. It is not in any store, and there is no iOS download yet. The interface is in Spanish, like the Mac app.

The phone connects directly to each host over SSH and runs the same [agent](../service/README.md) as the Mac app, with the same protocol. There is no account or central server. The phone must be able to reach each host, for example on the same network or through a VPN.

| | Mac | Mobile |
| --- | --- | --- |
| Summary, five-minute trends, logical processors | Yes | Yes |
| Disks and volumes, top processes | Yes | Yes |
| End your processes after confirming | Yes | Yes |
| Your own order for the machines | Yes | Yes |
| Traffic, ping and packet loss | Yes | Yes |
| Speed test | Yes | Not yet |
| Choose the metrics in the list | Yes | Not yet |
| Notifications and widgets | No | Not yet |

## Add a host

1. Install the agent on the host [from your computer](../README.md#add-a-remote-host).
2. In the app, enter its address, SSH user and port. Compare the fingerprint with the one on the host. No credentials are sent before you confirm it.
3. Open **Autorizar este móvil**, send the command to your computer and run it on the host as the same user.

## Security

- The app creates its own Ed25519 key and keeps it in the iOS Keychain or encrypted with the Android Keystore. It is excluded from backups and never shown. On Android the list of machines is not copied to a new phone either, because that phone needs its own key on each host.
- The generated `authorized_keys` line uses `restrict` and a forced `command`. That key can only start the agent. It cannot open a shell, forward ports or run anything else. Through the agent, it can [end processes](../service/README.md#end-a-process) of that user, which the app only does after a confirmation.
- A host whose fingerprint changes is blocked until you review it. Passwords are never used.
- Connections close when the app goes to the background.

To revoke a phone, delete its line, which ends in `FleetBar`, from `~/.ssh/authorized_keys` on each host.

## Build and test

Use Flutter 3.47 or later. Android needs its SDK and a full JDK 17 or later. iOS needs a Mac with Xcode. Run these commands from `app/`.

```sh
dart format --set-exit-if-changed lib test integration_test test_driver
flutter analyze
flutter test
flutter build apk --release
flutter build ios --release --no-codesign
```

Your release APK is signed with the local debug key. That is enough to try it on your own phone, but Android will not install it over a downloaded one. The published APK is signed with a separate key by [package-android.sh](../scripts/package-android.sh). Running on a real iPhone needs an Apple developer team selected in Xcode.

The SSH tests use the real agent inside a disposable container that only listens on loopback. They need Docker and Go.

```sh
tool/fixture.sh start
flutter test --run-skipped --tags ssh
tool/e2e.sh emulator-5554 10.0.2.2     # Android emulator
tool/e2e.sh SIMULATOR_ID 127.0.0.1     # iOS Simulator
tool/fixture.sh stop
```

Use Android Emulator 37.4 or later. Version 37.3.10 exits with code 132 as soon as Flutter draws with Impeller, because it does not accept an empty `glInvalidateFramebuffer` call. Phones are not affected. If you have to stay on that version, add `--no-enable-impeller` to `flutter run` or at the end of the `tool/e2e.sh` command.

`tool/e2e.sh` deletes the hosts and key of the app on that device. It adds a host from scratch, authorizes the generated key and reads the metrics. It then saves screenshots with made-up data in `build/screenshots`.

`lib/core` holds the protocol, SSH and readings, and `lib/ui` the screens. Warning levels and formats must match [FleetCore](../mac/Sources/FleetCore/). `tool/icons.sh` renders the launcher icons from the Mac icon.
