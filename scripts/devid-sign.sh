#!/bin/sh
# Developer ID signs a built Stats.app from the inside out, using an identity
# that is already in the login keychain of the Mac running this script.
# No certificate is exported, copied or stored anywhere else.
#
# SIGN_IDENTITY: SHA-1 or common name of a "Developer ID Application" identity.
# TEAM_ID: its Apple team id (used for the app-group entitlement).
set -eu

APP="${1:?usage: devid-sign.sh /path/to/Stats.app}"
: "${SIGN_IDENTITY:?set SIGN_IDENTITY}"
: "${TEAM_ID:?set TEAM_ID}"
[ -d "$APP" ] || { echo "error: $APP not found"; exit 1; }

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

render() { sed "s/\$(TeamIdentifierPrefix)/${TEAM_ID}./g" "$1" > "$2"; }
render "$ROOT/Stats/Supporting Files/Stats.entitlements" "$WORK/app.entitlements"
render "$ROOT/Widgets/Supporting Files/Widgets.entitlements" "$WORK/widgets.entitlements"
cp "$ROOT/LaunchAtLogin/LaunchAtLogin.entitlements" "$WORK/login.entitlements"

sign() {
    /usr/bin/codesign --force --sign "$SIGN_IDENTITY" --timestamp --options runtime "$@"
}

# 1. frameworks (inside the app and inside the widget extension)
for fw in "$APP"/Contents/Frameworks/*.framework "$APP"/Contents/PlugIns/*.appex/Contents/Frameworks/*.framework; do
    [ -d "$fw" ] && sign "$fw"
done
# 2. bundled command-line tools (smc)
for tool in "$APP"/Contents/Resources/smc "$APP"/Contents/MacOS/smc; do
    [ -f "$tool" ] && sign --identifier eu.exelban.Stats.smc "$tool"
done
# 3. fan-control helper; its identifier must match SMPrivilegedExecutables
HELPER="$APP/Contents/Library/LaunchServices/eu.exelban.Stats.SMC.Helper"
[ -f "$HELPER" ] || { echo "error: fan helper missing at $HELPER"; exit 1; }
sign --identifier eu.exelban.Stats.SMC.Helper "$HELPER"
# 4. widget extension and login item
for appex in "$APP"/Contents/PlugIns/*.appex; do
    [ -d "$appex" ] && sign --entitlements "$WORK/widgets.entitlements" "$appex"
done
for item in "$APP"/Contents/Library/LoginItems/*.app; do
    [ -d "$item" ] && sign --entitlements "$WORK/login.entitlements" "$item"
done
# 5. the app
sign --entitlements "$WORK/app.entitlements" "$APP"

/usr/bin/codesign --verify --deep --strict --verbose=2 "$APP"
/usr/bin/codesign -dv "$APP" 2>&1 | grep -E "^(Authority|TeamIdentifier|Identifier)=" | head -3
echo "Developer ID signed: $APP"
