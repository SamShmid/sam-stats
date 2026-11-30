# Building on macOS

## Requirements

- macOS with Xcode 26 or newer. The project needs the macOS 26 SDK and Icon Composer, both part of Xcode 26. Xcode 16.4 fails with a missing SDK field in `Modules/RAM/readers.swift` (this is upstream behaviour, not caused by the fork).
- If the default Xcode is older, point the build at a newer one for the current shell only. This changes no system setting:

```
export DEVELOPER_DIR=/path/to/Xcode-26.app/Contents/Developer
```

- Python 3 (ships with Xcode command line tools). No Homebrew packages, no downloads.

## Steps

```
make audit      # static local-only audit
make test-smc   # 50 Intel-branch and 64 Apple-Silicon-branch sensor tests with fake hardware
make build      # xcodebuild, Release, universal (x86_64 + arm64), unsigned
make sign       # ad-hoc signature, inside out
make verify     # inspects every binary in the bundle
make package    # dist/Sam-stats-<version>.zip and its SHA-256
```

`make all` runs them in that order. Output: `build/Build/Products/Release/Sam-stats.app` and `dist/Sam-stats-<version>.zip`.

The zip is not byte-for-byte reproducible: timestamps and the ad-hoc signature differ between builds. What is reproducible is the recipe, from a pinned commit, with no network access during the build.

## What kind of signature this is

Ad-hoc. That means:

- No Apple Developer ID, no Apple notarization, no team identifier.
- `codesign --verify --deep --strict` passes. `spctl -a -t exec` says `rejected`, which is the expected Gatekeeper answer for any app that is not notarized.
- The hardened runtime flag is set.
- Applied entitlements: `com.apple.security.cs.disable-library-validation` and `com.apple.security.personal-information.location` on the app, `com.apple.security.app-sandbox` on the widget extension and on the login item helper. None of them grants network access. The widget extension and login item are sandboxed without a network entitlement, so macOS itself blocks outbound connections from those two. The main app is not sandboxed (it could not read sensors if it were), so for the main app the guarantee is the absence of networking code, not an OS block.
- The app group entitlement is not applied, because it belongs to an Apple team. Effect: the optional desktop widgets (WidgetKit) may not receive data from the app in an ad-hoc build. Menu bar widgets and popups do not depend on it.

## Opening it on another Mac

A zip downloaded with a browser is marked as quarantined. On first launch macOS will refuse to open an app that is not notarized. The supported way to allow one specific app:

1. Unzip, move `Sam-stats.app` to Applications, double-click it once. macOS shows a warning and does not open it.
2. Open System Settings, Privacy and Security, scroll to Security. There is a line about Stats being blocked with an Open Anyway button. Click it and confirm with your password or Touch ID.
3. Launch it again and confirm once more. After that it opens normally.

This approves this one app only. It does not turn Gatekeeper off. Do not disable Gatekeeper or SIP for this.

Check the download before allowing it:

```
shasum -a 256 Sam-stats-3.1.2.zip
```

and compare with the published SHA-256.

## macOS permissions the app may ask for

- Menu bar: on macOS 26 allow Stats under System Settings, Menu Bar.
- Location Services: only if you press the button to show the Wi-Fi name. The app asks for authorization and never requests a position fix.
- Bluetooth: only for the Bluetooth module (battery level of paired devices).
- Start at login: uses the bundled login item helper.

## If the upstream app was installed before

The fork keeps the upstream bundle identifier `eu.exelban.Stats`, so it reuses existing preferences. Old settings for removed features are ignored. If the upstream fan helper was ever installed, it stays on the system until removed. `Sam-stats.app/Contents/Resources/Scripts/uninstall.sh` (upstream's script, kept) removes the helper, the app and its data; it asks for an administrator password.
