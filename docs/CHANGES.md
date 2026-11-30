# Changes against upstream

Base: exelban/stats tag `v3.1.2`, commit `fa4235cd83f19f05d9369dd10c3d2ca8ab880fc6` (first fork base: `v3.1.0`, `ed5ac2677fde44fbeee9fcff557228bc7b31a440`).

## Upstream 3.1.0 to 3.1.2 (merged Nov 30, 2026)

Taken: redesigned popups (CPU, GPU, RAM, Disk, Battery, Sensors, Network, Clock), popups and previews loaded on demand with lower memory use, gradient fill option for the Network chart widget, fix for network speed spikes, popup closing fix, fan helper removal fix, zero memory shown as 0 KB, DB write tidy-up, SwiftLint config, translations.

Left out, because each one sends data off the Mac or opens the web:

| Upstream change | Why left out |
|---|---|
| System Stats client: sensor-name registration (POST to `/v1/machine`), smaller MQTT sensor payload | cloud upload; the client is deleted |
| Sensors reader passing sensor names to the System Stats client | feeds the cloud upload |
| Remote module and "shared Remote snapshots", `Sensors_List.remote()` | cloud viewer and its serializer |
| Updater changes | update check against upstream servers |
| Network popup and preview redesign: public IP rows and refresh button, country flag option, internet status, latency, jitter, connectivity history | public IP lookup and ICMP/HTTP probe |
| Network `$icmp.*` text widget variables, connectivity notification, public IP settings | same probe and lookup |
| Clock "Sync with NTP server" setting | NTP to pool.ntp.org |
| System Stats web link in the popup header, `LinkButton`, sponsor and bug-report buttons | open web pages |
| Support window shown after a popup closes | donation window |
| Settings import keeping cloud tokens | cloud account |
| `.github/workflows/linter.yaml` | upstream CI, downloads SwiftLint |

The redesigned Network dashboard shows Status (local link state), Interface and Local IP in place of internet status, latency and jitter.


## Removed (code deleted, not disabled)

| Area | What went | Where |
|---|---|---|
| Updates | version check against api.mac-stats.com and api.github.com, DMG download, silent self-install, update window, update settings, update page of the setup assistant, updater script | `Kit/plugins/Updater.swift`, `Stats/Views/Update.swift`, `Kit/scripts/updater.sh`, parts of `Stats/AppDelegate.swift`, `Stats/helpers.swift`, `Stats/Views/AppSettings.swift`, `Stats/Views/Setup.swift` |
| Cloud | System Stats account (OAuth), device registration, metric upload over MQTT/WebSocket, remote control and remote update, keychain tokens | `Kit/plugins/SystemStats.swift`, the upload hook in `Kit/module/reader.swift`, settings section, `remote()` serializers in every module |
| Remote module | viewer for machines stored in the cloud service | `Modules/Remote/`, its Xcode target |
| Public IP | lookup through `curl` to ip.mac-stats.com, country and flag, refresh timer, notification, text widget variables | `Modules/Net/*` |
| Connectivity probe | ICMP echo to 1.1.1.1, HTTP HEAD to google.com, DNS lookups, latency and jitter rows, history grid, connection notification | `Modules/Net/*` |
| NTP | optional time sync with pool.ntp.org | `Modules/Clock/reader.swift`, `settings.swift` |
| Web links | donation window that opened by itself, sponsor buttons, bug report button, help links, the generic link button | `Stats/Views/Support.swift`, `Settings.swift`, `Setup.swift`, `Kit/helpers.swift`, `Kit/module/popup.swift`, `Modules/Net/settings.swift`, `Modules/Clock/settings.swift` |
| Web engine | WebKit view used for the text widget help | `Kit/helpers.swift` (`HelpHUD` now shows plain text) |
| Push registration | `registerForRemoteNotifications` | went with the updater |
| Plist | `NSAppTransportSecurity` / `NSAllowsArbitraryLoads` | `Stats/Supporting Files/Info.plist` |
| Linked library | CFNetwork (one call that read proxy settings, replaced by the SystemConfiguration equivalent) | `Modules/Net/readers.swift`, `settings.swift` |
| Repo tooling | upstream GitHub workflows, funding and issue templates, remote installer, notarization Makefile, developer-ID export options, three dev scripts that were shipped inside Kit.framework | `.github/`, `Kit/scripts/install.sh`, `Makefile`, `exportOptions.plist`, `Kit/scripts/{i18n,changelog,SMJobBlessUtil}.py` |

## Changed behaviour

- Network status dot widget: was driven by the internet probe, now follows the local link state.
- Network text widget default: `$addr.private - $status` instead of the public address. The variables `$addr.public*`, `$addr.countryCode`, `$addr.flag` and `$icmp.*` no longer exist.
- Network desktop widget: shows the local IP instead of the public IP.
- Fans: speed, percentage, and control (Automatic / Manual / max) through the local fan helper, restored Nov 22 2026. The helper is a root background service that only talks to the Stats app signed by team YDVVF4HW49 over local XPC; it has no network access.
- Help panel for text widgets: plain text.
- Setup assistant: four pages instead of five.

## Kept on purpose

- Interface byte counters (`getifaddrs`, `sysctl`), link state (`SCNetworkReachability` with a zero address, which only reads flags), SystemConfiguration and CoreWLAN reads, `nettop` for per-process counters. None of these send packets.
- CoreLocation authorization, so macOS will reveal the Wi-Fi name. No position is requested. The button opens the Location Services pane of System Settings.
- Bluetooth battery readings (IOBluetooth, CoreBluetooth). This talks to already paired devices over Bluetooth radio, not over IP. It is the one feature that communicates with something outside the Mac; disable the Bluetooth module if that is not wanted.
- Local subprocesses: `top`, `ps`, `pmset`, `uptime`, `nettop`, `diskutil`, `system_profiler`, and `sh -c "kill -9 <pid>"` for the kill-process button.
- Login item helper for start at login.
- `Kit/lldb/libleveldb.a`: upstream's prebuilt LevelDB with Snappy, used for local history. Its SHA-256 is pinned in the audit and it contains none of the network symbols the audit looks for. It was not rebuilt from source here; `Kit/scripts/build-leveldb.py` is upstream's pinned, checksummed recipe for doing so (it downloads source, so it is a build-time tool only).
- `SMC/smc.swift` and the `SMC` command line target: embedded in the app again; the fan helper runs a root-only copy of it to change fan mode and speed.
- Localisation files still contain strings for removed features. They are unused.

## Added

- `audit/local_only_audit.py`: regression guard.
- `scripts/adhoc-sign.sh`, `scripts/verify-bundle.sh`, `scripts/runtime-watch.sh`.
- `Makefile` for local builds, `docs/`, `.forgejo/` workflows (see `docs/RELEASE_AUTOMATION.md`).
- `updater/`: the separate updater, which reads releases from the public GitHub copy.
- `scripts/public-scan.py`: checks the source tree that goes to the public GitHub copy.

## Network audit (Nov 30, 2026, whole codebase)

The app has no networking code: no URL loading, sockets, DNS, web views, cloud or push APIs (checked by `make audit` and by a manual read of every `URL(`, `NSWorkspace.open`, subprocess, Bluetooth, Wi-Fi and location call). What remains that touches anything outside the process, and why:

- `SCNetworkReachability` with the zero address: reads link flags, sends nothing.
- CoreWLAN and SystemConfiguration reads, `getifaddrs`, `sysctl`, `nettop`: local counters and Wi-Fi details.
- CoreLocation: authorization only, so macOS reveals the Wi-Fi name; no location is requested. The button opens the Location Services pane of System Settings (`x-apple.systempreferences:` URL, local).
- Bluetooth (IOBluetooth, CoreBluetooth): battery levels of paired devices over the radio.
- The fan helper: root launchd service, local XPC with the app only.
- `NSWorkspace` opens Calendar, Finder and Activity Monitor (local apps).
- Outside the app: the updater (GitHub API and release download), and at build time on the release Mac only, notarization with Apple and the GitHub publish step.
