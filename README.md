# Sam-stats

A macOS menu bar system monitor. It is a fork of [exelban/stats](https://github.com/exelban/stats) (Stats, by Serhiy Mytrovtsiy, MIT license) with every part that talks to the internet removed: no telemetry, no cloud account, no public IP lookup, no connectivity pings, no web links. The code for those features is deleted, not switched off. The one thing that goes online is the app's own update check, which asks this repository's GitHub releases for a newer version; you can turn it off.

All the credit for the app goes to exelban and the Stats contributors. This fork also adds a menu bar editor to the Dashboard. It is not affiliated with or endorsed by the upstream author, so please do not report problems with this fork upstream.

Current base: upstream Stats 3.1.2 with selected fixes from 3.1.3 and 3.1.4.

## Install

Requires macOS 12 or newer, Apple silicon or Intel.

1. Download `Sam-stats-<version>.zip` from the [latest release](https://github.com/SamShmid/sam-stats/releases/latest).
2. Double-click the zip to unzip it, then drag `Sam-stats.app` into your **Applications** folder. Run it from there: the app can only update itself when it is in a folder you can write to, and macOS runs apps opened straight from Downloads from a temporary read-only copy.
3. Open Sam-stats. Releases are signed with a Developer ID and notarized by Apple, so macOS asks once whether you want to open an app downloaded from the internet. Click **Open**. If macOS says it cannot open the app, go to **System Settings > Privacy & Security**, scroll down, click **Open Anyway** next to the message about Sam-stats, and confirm ([Apple's guide](https://support.apple.com/en-us/102445)).
4. The setup assistant opens on first launch. Sam-stats lives in the menu bar. Enable **Show icon in dock** in Settings to keep its running icon in the Dock and the app switcher even with every window closed. You do not need to pin it.
5. On macOS 26, if no icons appear in the menu bar, allow Sam-stats under **System Settings > Menu Bar**.

To check a download by hand before opening it, compare the zip's SHA-256 with the one in the release notes (also in the release's `SHA256SUMS` file), then check the signature and notarization:

```
shasum -a 256 Sam-stats-3.1.2.zip
codesign --verify --deep --strict Sam-stats.app && spctl -a -t exec -vv Sam-stats.app
```

`spctl` should print `source=Notarized Developer ID`.

### Arrange the menu bar

Open Dashboard and click Edit. Drag modules into order, or select a module and use the arrows. Minus hides a module while keeping its readers active. Plus restores it. Disabled modules and modules with no active widgets stay out of the editor. Click Done to save or Cancel to discard the edit.

Saving a new layout groups separate menu bar items into one. Reordering an existing summary chart keeps the chart. Hiding modules from a summary switches the display to individual widgets in the group.

In combined widget mode, Sam-stats shows as many widgets as fit, starting from the left of your Dashboard layout. Put your most important widget first. Sam-stats keeps requesting room for that widget even when the bar is crowded. When space runs out, Dashboard shows how many widgets are temporarily hidden. They return automatically as space opens up.

To request the full width even when other menu bar items may disappear, turn on **Settings > Combined modules > Always show all widgets**. If macOS hides the group, Sam-stats drops widgets from the end until the group fits. It tries to bring them back when space opens up. If even the first widget cannot fit, open Sam-stats from the Dock or Applications to change the layout.

### Permissions and prompts

Sam-stats needs no permissions to show CPU, GPU, memory, disk, sensor, battery and network counters. Some optional features ask for one:

- **Fan control** (Sensors module): reading fan speeds needs nothing. Changing fan mode or speed needs the bundled fan helper, a small background service that talks only to Sam-stats on this Mac. Click **Install fan helper** in the Sensors popup; macOS asks you to allow it under **System Settings > General > Login Items & Extensions** (Allow in the Background). The helper has no network access.
- **Wi-Fi name** (Network module): macOS only reveals the Wi-Fi network name to apps with Location Services permission. The Network popup has a button for it. No location is ever requested.
- **Start at login**: a switch in Settings; macOS lists Sam-stats under Login Items.
- **Bluetooth** (battery levels of paired devices): macOS may ask for Bluetooth access the first time the module reads it.

## Updates

Sam-stats checks for updates itself, the way apps that use [Sparkle](https://sparkle-project.org/documentation/customization/) do:

- **When:** at launch, then once every 24 hours while it stays open (counted from the last check, so a Mac that slept through the time checks soon after it wakes).
- **What it asks:** the GitHub API for the latest release of this repository (`SamShmid/sam-stats`). Drafts and pre-releases are ignored. The request carries only the headers macOS adds to any web request (`Accept`, `Accept-Language` with your preferred languages, `Accept-Encoding`) and the User-Agent `Sam-stats`; no cookies, no account, ID or analytics. GitHub sees your IP address, as with any download from it.
- **When there is a newer version:** a window shows the release notes with **Install and Relaunch** or **Later**. Later asks again at the next check. The window does not block the app: the menu bar keeps updating while it is open.
- **Before installing**, it downloads the zip from that release and checks it. If any check fails, nothing is installed and the current version keeps running:
  - the SHA-256 of the zip matches the one published in the release notes;
  - every file in the zip stays inside `Sam-stats.app` (no absolute paths, no `..`, no links pointing outside, no entries hidden from the zip's directory), and the download and the unpacked app stay under 256 MB and 1 GB (a release is about 8 MB and 20 MB);
  - the app is signed with the Developer ID of team `YDVVF4HW49`, every part of the signature is valid, and Apple notarized it (Gatekeeper reports `source=Notarized Developer ID`). For this check macOS may itself contact Apple about the notarization ticket, as it does when you open any downloaded app;
  - the bundle identifier is `eu.exelban.Stats` and the build number matches the release.
- **Installing:** it replaces the app in place (same path, so Login Items and the fan helper approval stay valid) and relaunches. The previous version goes to the Trash. If the replacement fails halfway, the previous version is kept, and the message says where it is.

**Settings > Updates** (in the app's Settings window) has three controls:

- **Check for updates automatically**: on by default. To opt out of automatic checks, turn it off; Sam-stats then never goes online unless you click Check for Updates.
- **Install updates automatically**: off by default. When on, a newer release that passes every check is installed and the app relaunches without asking.
- **Check for Updates…**: checks now and tells you the result, so you can update by hand any time, whether or not automatic checks are on. Sam-stats has no menu of its own in the menu bar, because it runs as a menu bar app; with **Show icon in dock** on, the same item is also in the Sam-stats application menu while the Settings window is in front.

Nothing else needs installing for updates: the check is part of the app. You can also update without the app's check: quit Sam-stats, download the new zip from the [releases page](https://github.com/SamShmid/sam-stats/releases), and replace the app in Applications.

The update check is the only network code in the app. It lives in one file, `Stats/ReleaseUpdates.swift`; the static audit fails the build if networking code or any other web address appears anywhere else, and `scripts/verify-bundle.sh` checks that the built app contains only the two GitHub addresses it uses. See [docs/CHANGES.md](docs/CHANGES.md) and [docs/RUNTIME_NETWORK_TEST.md](docs/RUNTIME_NETWORK_TEST.md).

A Homebrew cask is possible later; there is none today.

## Uninstall

1. Quit Sam-stats (Settings window, **Close application**).
2. If you installed the fan helper, switch Sam-stats off under **System Settings > General > Login Items & Extensions** (Allow in the Background). The helper runs from inside the app, so it goes with it.
3. Move `Sam-stats.app` from Applications to the Trash.
4. Optional, to remove settings and history: `defaults delete eu.exelban.Stats`, then move `~/Library/Application Support/Stats` to the Trash if it exists.

## What it shows

CPU, GPU, memory, disks, sensors and fans (including fan control through the local helper), battery, Bluetooth device battery, clock, and the network counters the system already keeps: bytes in and out per interface, link state, local IP, Wi-Fi details, and per-process traffic as counted by macOS. Reading those counters sends no packets.

## What was removed

- Upstream's update checks against its servers and GitHub, its DMG download and silent self-install, and its update window (replaced by the update check above, against this repository only).
- The System Stats cloud service: account sign-in, device registration, metric upload (MQTT/WebSocket), sensor-name upload, remote control, remote updates, and the Remote module.
- Public IP and country lookup.
- The internet connectivity probe (ICMP ping to 1.1.1.1, HTTP check of google.com) and the latency, jitter and connectivity history it fed. The Network popup shows the local link state, interface and local IP instead.
- NTP time sync in the Clock module.
- The donation window that opened by itself, sponsor and bug-report buttons, the "open in browser" links and the web view used for help text.
- Upstream's GitHub workflows, remote installer and notarization scripts.

What stays and why is listed in [docs/CHANGES.md](docs/CHANGES.md): reading local counters, Bluetooth (talks to paired devices over the radio, not the internet), the local fan helper (talks to the app over local XPC only), and local tools such as `top`, `nettop` and `diskutil`.

A static audit (`make audit`, in `audit/local_only_audit.py`) fails the build if networking APIs, URLs or the removed code come back outside the update check, and `scripts/verify-bundle.sh` checks the built app for network libraries and symbols.

## Releases

Releases are built from the tagged commit, Developer ID signed and notarized by Sam's own signing service, checked again, then published here with the zip, a `SHA256SUMS` file and the source for that release. Each release's notes carry the zip's SHA-256. The tag is `local-v<version>-<build>`; the build number is what the update check compares.

## Build

macOS with Xcode 26 or newer. No other tools, no downloads during the build.

```
make audit      # static local-only audit
make test       # unit tests, including the update check against local fixtures
make test-smc   # sensor reader tests with fake hardware
make build      # compile, unsigned
make sign       # ad-hoc signature
make verify     # inspect the built bundle
make package    # zip in dist/ and print its SHA-256
```

Details are in [docs/MACOS_BUILD.md](docs/MACOS_BUILD.md). A locally built, ad-hoc signed app finds updates but refuses to install them, because they must be signed by team `YDVVF4HW49`.

## License

MIT, same as upstream, with the original copyright kept: see [LICENSE](LICENSE) (Copyright (c) 2019 Serhiy Mytrovtsiy). The bundled LevelDB and Snappy keep their own licenses in `Kit/lldb/`.
