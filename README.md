# Sam-stats

A macOS menu bar system monitor. It is a fork of [exelban/stats](https://github.com/exelban/stats) (Stats, by Serhiy Mytrovtsiy, MIT license) with every part that talks to the internet on its own removed, just in case: no telemetry, no update checks, no cloud account, no public IP lookup, no connectivity pings, no web links. The code for those features is deleted, not switched off.

All the credit for the app goes to exelban and the Stats contributors. This fork only takes things out and keeps up with upstream releases. It is not affiliated with or endorsed by the upstream author, so please do not report problems with this fork upstream.

Current base: upstream Stats 3.1.2.

## What it shows

CPU, GPU, memory, disks, sensors and fans (including fan control through the local helper), battery, Bluetooth device battery, clock, and the network counters the system already keeps: bytes in and out per interface, link state, local IP, Wi-Fi details, and per-process traffic as counted by macOS. Reading those counters sends no packets.

## What was removed

- Update checks against the upstream servers and GitHub, the update download and self-install, the update window and settings.
- The System Stats cloud service: account sign-in, device registration, metric upload (MQTT/WebSocket), sensor-name upload, remote control, remote updates, and the Remote module.
- Public IP and country lookup.
- The internet connectivity probe (ICMP ping to 1.1.1.1, HTTP check of google.com) and the latency, jitter and connectivity history it fed. The Network popup shows the local link state, interface and local IP instead.
- NTP time sync in the Clock module.
- The donation window that opened by itself, sponsor and bug-report buttons, the "open in browser" links and the web view used for help text.
- Upstream's GitHub workflows, remote installer and notarization scripts.

What stays and why is listed in [docs/CHANGES.md](docs/CHANGES.md): reading local counters, Bluetooth (talks to paired devices over the radio, not the internet), the local fan helper (talks to the app over local XPC only), and local tools such as `top`, `nettop` and `diskutil`.

A static audit (`make audit`, in `audit/local_only_audit.py`) fails the build if networking APIs, URLs or the removed code come back, and `scripts/verify-bundle.sh` checks the built app for network libraries and symbols. [docs/RUNTIME_NETWORK_TEST.md](docs/RUNTIME_NETWORK_TEST.md) describes how to watch a running build for connections.

## Updates

The app itself never checks for updates. A separate updater, outside the app, does: `updater/sam-stats-update`, installed with `sh updater/install.sh` as a per-user LaunchAgent that runs at login and once a day.

It asks the GitHub API for the latest release of this repository (SamShmid/sam-stats), and only if that release has a higher build number than the installed app does it download the zip from this repository's release. Before installing it checks:

- the SHA-256 of the zip against the one published in the release notes,
- the code signature, and that it is signed by the Developer ID team `YDVVF4HW49`,
- Apple notarization (Gatekeeper),
- the bundle identifier and build number.

If any check fails it installs nothing. Those GitHub requests are the only network traffic of Sam-stats, and they come from the updater, not from the app. (The Gatekeeper check is done by macOS, which may itself ask Apple about the notarization ticket.) To remove the updater: `launchctl bootout gui/$(id -u)/com.sam.sam-stats-update`, then delete `~/Library/LaunchAgents/com.sam.sam-stats-update.plist` and `~/Library/Application Support/Sam-stats Updater`.

## Releases

Releases are built, Developer ID signed and notarized on Sam's own build Mac, then published here with the zip, a `SHA256SUMS` file and the source for that release. Each release's notes carry the zip's SHA-256. To check a download by hand:

```
shasum -a 256 Sam-stats-3.1.2.zip
codesign --verify --deep --strict Sam-stats.app && spctl -a -t exec -vv Sam-stats.app
```

## Build

macOS with Xcode 26 or newer. No other tools, no downloads during the build.

```
make audit      # static local-only audit
make test-smc   # sensor reader tests with fake hardware
make build      # compile, unsigned
make sign       # ad-hoc signature
make verify     # inspect the built bundle
make package    # zip in dist/ and print its SHA-256
```

Details are in [docs/MACOS_BUILD.md](docs/MACOS_BUILD.md).

## License

MIT, same as upstream, with the original copyright kept: see [LICENSE](LICENSE) (Copyright (c) 2019 Serhiy Mytrovtsiy). The bundled LevelDB and Snappy keep their own licenses in `Kit/lldb/`.
