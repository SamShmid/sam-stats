#!/bin/sh
# Ad-hoc signs a built Stats.app from the inside out.
# Ad-hoc means: no Apple Developer ID, no notarization, no identity. It only
# gives the bundle a consistent local signature so macOS can run it.
#
# Entitlements: only keys that need no provisioning profile are applied.
# The application-groups entitlement is left out, because it is tied to an
# Apple team and an ad-hoc signature has none.
set -eu

APP="${1:?usage: adhoc-sign.sh /path/to/Stats.app}"
[ -d "$APP" ] || { echo "error: $APP not found"; exit 1; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

cat > "$WORK/app.entitlements" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>com.apple.security.cs.disable-library-validation</key>
	<true/>
	<key>com.apple.security.personal-information.location</key>
	<true/>
</dict>
</plist>
PLIST

cat > "$WORK/sandbox.entitlements" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>com.apple.security.app-sandbox</key>
	<true/>
</dict>
</plist>
PLIST

sign() {
    /usr/bin/codesign --force --sign - --timestamp=none "$@"
}

# 1. frameworks
for fw in "$APP"/Contents/Frameworks/*.framework; do
    [ -d "$fw" ] && sign "$fw"
done
# 2. widget extension (sandboxed, no outgoing network entitlement)
for appex in "$APP"/Contents/PlugIns/*.appex; do
    [ -d "$appex" ] || continue
    for fw in "$appex"/Contents/Frameworks/*.framework; do
        [ -d "$fw" ] && sign "$fw"
    done
    sign --options runtime --entitlements "$WORK/sandbox.entitlements" "$appex"
done
# 3. login item helper
for item in "$APP"/Contents/Library/LoginItems/*.app; do
    [ -d "$item" ] && sign --options runtime --entitlements "$WORK/sandbox.entitlements" "$item"
done
# 4. the app itself
sign --options runtime --entitlements "$WORK/app.entitlements" "$APP"

/usr/bin/codesign --verify --deep --strict --verbose=2 "$APP"
echo "ad-hoc signed: $APP"
