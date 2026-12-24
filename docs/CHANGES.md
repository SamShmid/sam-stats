# Changes against upstream

Base: exelban/stats tag `v3.1.2`, commit `fa4235cd83f19f05d9369dd10c3d2ca8ab880fc6` (first fork base: `v3.1.0`, `ed5ac2677fde44fbeee9fcff557228bc7b31a440`).

## Dock opening (build 16)

Opening Sam-stats from the Dock brings the dashboard or your current settings back to the front, including immediately after launch and when minimized.

## Menu bar spacing and crowded menu bars (build 15)

Combined widgets have a fixed four-point gap, including on each side of a separator. The spacing picker is gone and earlier spacing preferences are ignored.

Combined mode counts only visible menu bar items and keeps the first Dashboard widget attached when space runs out. Other widgets return in order when space opens up. The saved layout and the full-width override are unchanged.

## Menu bar space and selected fixes (build 13)

Combined widgets yield space to other apps by default. Dashboard reports the hidden count without changing the saved layout. Settings offers an override. Space estimates use local window geometry without capturing screen contents.

Seven fixes from Stats 3.1.3 and 3.1.4 address overlapping widgets, Clock width, charging power, unavailable CPU readings, fan percentages, overlapping disk reads and disk space used by stale records. The local-only updater is unchanged.

## Separate updater removed (Dec 1, 2026)

Every Mac that ran the separate updater is on build 9 and the switch-over has removed it there, so the switch-over is gone too: `removeOldLaunchAgent`, its constants and its call at launch in `Stats/ReleaseUpdates.swift`, its test in `Tests/ReleaseUpdatesTests.swift`, the `updater/` folder (`README.md`, `install.sh`, `sam-stats-update`) and the audit allowances that existed only for them (the `launchctl` subprocess in `ReleaseUpdates.swift`, the old folder name, the `updater/` exclusion). The in-app update check and all its checks are unchanged.

## In-app update check (Dec 1, 2026)

Sam asked for updates from inside the app in place of the separate LaunchAgent updater (since removed, see above), so there is no script to install or run. This is the app's only network code, in one file, `Stats/ReleaseUpdates.swift`:

- At launch, then every 24 hours while the app is open (from the date of the last check, so sleep does not push it back), and from "Check for Updates…" (Settings, Updates, and the application menu), it fetches `https://api.github.com/repos/SamShmid/sam-stats/releases/latest`. Nothing else is sent: no cookies, no cache, no ID.
- If that release has a higher build number, it shows the release notes with Install and Relaunch / Later in a non-modal window (the widgets update through the main queue, so a modal alert would freeze them), or with "Install updates automatically" on, installs without asking.
- It downloads the release's zip only from `https://github.com/SamShmid/sam-stats/releases/download/<tag>/` (GitHub redirects the download to its file host; https redirects only) and checks, as the old script did: SHA-256 against the release notes, every zip entry inside `Sam-stats.app` (no absolute paths, no `..`, links only inside the bundle, nothing written through a link; local entries back to back in central-directory order with the same names, methods and sizes, end record exactly at end of file, so nothing is hidden from the check), at most 256 MB downloaded and 1 GB unpacked, bundle id and build number read again from the staged copy that is moved into place, Developer ID of team YDVVF4HW49 with a notarization ticket (code signing requirement, strict, nested code), Gatekeeper `source=Notarized Developer ID` (spctl), bundle id `eu.exelban.Stats`, and the build number. Then it swaps the app in place and relaunches; the old copy goes to the Trash. If the new copy cannot be moved in and the old one cannot be moved back, the old one is left visible as "Sam-stats (previous version).app" and the message (shown even for automatic installs) says how to recover.
- It does not try to install when the app is translocated or its folder is not writable.
- Settings: "Check for updates automatically" (on), "Install updates automatically" (off), "Check for Updates…".
- One-time switch-over, in build 9 (`local-v3.1.2-9`) only: when the app ran from `/Applications/Sam-stats.app` and found the old LaunchAgent, it ran `launchctl bootout` and `launchctl disable` for `com.sam.sam-stats-update` and moved its plist and its support folder to the Trash. Removed in the next release (below).

How it is held to that: `make audit` allows URLSession and URL literals only in that file and only those two addresses; `scripts/verify-bundle.sh` allows NSURLSession only in the main binary and only those two strings; `make test` runs the checks against local fixtures (`Tests/ReleaseUpdatesTests.swift`); a runtime watch (docs/RUNTIME_NETWORK_TEST.md) shows one connection, to GitHub, at launch.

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
| Updates (upstream's) | version check against api.mac-stats.com and api.github.com (upstream's repository), DMG download, silent self-install, update window, update settings, update page of the setup assistant, updater script. Replaced by Sam-stats' own check, see above | `Kit/plugins/Updater.swift`, `Stats/Views/Update.swift`, `Kit/scripts/updater.sh`, parts of `Stats/AppDelegate.swift`, `Stats/helpers.swift`, `Stats/Views/AppSettings.swift`, `Stats/Views/Setup.swift` |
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
- `Stats/ReleaseUpdates.swift`: the in-app update check, and `Tests/ReleaseUpdatesTests.swift`.
- `scripts/public-scan.py`: checks the source tree that goes to the public GitHub copy.

## Network audit (Dec 1, 2026, whole codebase)

The app's only networking code is the update check in `Stats/ReleaseUpdates.swift` (URLSession to the two GitHub addresses above). There are no sockets, DNS calls, web views, cloud or push APIs anywhere else (checked by `make audit` and by a manual read of every `URL(`, `NSWorkspace.open`, subprocess, Bluetooth, Wi-Fi and location call). What touches anything outside the process, and why:

- The update check: GitHub API and release download, as above. Can be turned off. While it verifies a download, macOS may itself ask Apple about the notarization ticket.

- `SCNetworkReachability` with the zero address: reads link flags, sends nothing.
- CoreWLAN and SystemConfiguration reads, `getifaddrs`, `sysctl`, `nettop`: local counters and Wi-Fi details.
- CoreLocation: authorization only, so macOS reveals the Wi-Fi name; no location is requested. The button opens the Location Services pane of System Settings (`x-apple.systempreferences:` URL, local).
- Bluetooth (IOBluetooth, CoreBluetooth): battery levels of paired devices over the radio.
- The fan helper: root launchd service, local XPC with the app only.
- `NSWorkspace` opens Calendar, Finder and Activity Monitor (local apps).
- Outside the app: signing and notarization with Apple on the signing service (apple-release), and on the release Mac only the GitHub publish step.
