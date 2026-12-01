#!/bin/bash
# Checks a built Stats.app for things the local-only fork must not ship.
# Static inspection of the bundle only. Not a runtime traffic test.
set -u

APP="${1:?usage: verify-bundle.sh /path/to/Stats.app}"
[ -d "$APP" ] || { echo "error: $APP not found"; exit 1; }
FAIL=0
bad() { echo "FAIL: $*"; FAIL=1; }
ok() { echo "ok:   $*"; }

# 1. removed components must not be in the bundle
for p in \
    Contents/Frameworks/Remote.framework \
    Contents/Resources/Scripts/updater.sh \
    Contents/Resources/Scripts/install.sh; do
    if [ -e "$APP/$p" ]; then bad "present: $p"; else ok "absent: $p"; fi
done

# 1b. fan control is back: its local helper and the smc tool must be present
for p in Contents/Library/LaunchServices/eu.exelban.Stats.SMC.Helper Contents/Resources/smc; do
    if [ -e "$APP/$p" ]; then ok "present: $p"; else bad "missing: $p"; fi
done

# 2. Info.plist keys
INFO="$APP/Contents/Info.plist"
for k in NSAppTransportSecurity SUFeedURL CFBundleURLTypes NSBonjourServices NSLocalNetworkUsageDescription; do
    if /usr/libexec/PlistBuddy -c "Print :$k" "$INFO" >/dev/null 2>&1; then bad "Info.plist has $k"; else ok "Info.plist has no $k"; fi
done

# 3. every Mach-O in the bundle: linked libraries and imported symbols
LIST="$(mktemp)"
trap 'rm -f "$LIST"' EXIT
find "$APP" -type f -print0 | while IFS= read -r -d '' f; do
    if /usr/bin/file -b "$f" | grep -q "Mach-O"; then echo "$f"; fi
done > "$LIST"
COUNT="$(wc -l < "$LIST" | tr -d ' ')"
echo "Mach-O files: $COUNT"
[ "$COUNT" -gt 0 ] || bad "no Mach-O files found"

while IFS= read -r f; do
    rel="${f#"$APP"/}"
    libs="$(/usr/bin/otool -L "$f" 2>/dev/null)"
    for lib in /WebKit.framework /Network.framework /CFNetwork.framework /CloudKit.framework /JavaScriptCore.framework libcurl libnetwork; do
        if echo "$libs" | grep -q "$lib"; then bad "$rel links $lib"; fi
    done
    syms="$(/usr/bin/nm -u "$f" 2>/dev/null)"
    for s in '_socket$' '_connect$' '_sendto$' '_recvfrom$' '_getaddrinfo$' '_gethostbyname' '_CFSocket' '_CFStream' '_CFHost' \
             '_nw_connection' '_nw_listener' 'NSURLSession' 'NSURLConnection' 'NSMutableURLRequest' 'WKWebView' \
             '_DNSService' '_res_query'; do
        # the update check (Stats/ReleaseUpdates.swift) is the app's only network use: URLSession in the main binary only
        if [ "$rel" = "Contents/MacOS/Stats" ] && [ "$s" = "NSURLSession" ]; then continue; fi
        if echo "$syms" | grep -Eq "$s"; then bad "$rel imports $s"; fi
    done
done < "$LIST"
[ "$FAIL" -eq 0 ] && ok "no network imports in $COUNT Mach-O files"

# 4. embedded strings: hostnames and URLs of the removed services
# (the fan helper embeds its Info.plist, whose DOCTYPE names Apple's plist DTD: a
# format identifier, never fetched)
while IFS= read -r f; do
    rel="${f#"$APP"/}"
    hits="$(/usr/bin/strings -a "$f" | grep -E 'mac-stats\.com|system-stats\.com|api\.github\.com|pool\.ntp\.org|google\.com|1\.1\.1\.1|https?://' | grep -v -F 'http://www.apple.com/DTDs/PropertyList-1.0.dtd' | sort -u)"
    # the main binary may carry exactly the update check's two addresses (Stats/ReleaseUpdates.swift)
    if [ "$rel" = "Contents/MacOS/Stats" ]; then
        hits="$(printf '%s\n' "$hits" | grep -v -x -F -e 'https://api.github.com/repos/SamShmid/sam-stats/releases/latest' \
            -e 'https://github.com/SamShmid/sam-stats/releases/download/' || true)"
    fi
    hits="$(printf '%s' "$hits" | head -5)"
    if [ -n "$hits" ]; then bad "$rel contains: $(echo "$hits" | tr '\n' ' ')"; fi
done < "$LIST"
[ "$FAIL" -eq 0 ] && ok "no service hostnames or web URLs in binaries"

# 5. signature and entitlements as actually applied
/usr/bin/codesign -dv "$APP" 2>&1 | grep -E "Signature|TeamIdentifier|flags|Authority" | sed 's/^/sig:  /'
ENT="$(/usr/bin/codesign -d --entitlements - --xml "$APP" 2>/dev/null)"
for e in com.apple.security.network.client com.apple.security.network.server com.apple.developer.networking aps-environment com.apple.developer.icloud; do
    if echo "$ENT" | grep -q "$e"; then bad "entitlement $e"; else ok "no entitlement $e"; fi
done

# 6. with a real identity, every Mach-O must carry the app's team id
TEAM="$(/usr/bin/codesign -dv "$APP" 2>&1 | sed -n 's/^TeamIdentifier=//p')"
if [ -n "$TEAM" ] && [ "$TEAM" != "not set" ]; then
    while IFS= read -r f; do
        t="$(/usr/bin/codesign -dv "$f" 2>&1 | sed -n 's/^TeamIdentifier=//p')"
        [ "$t" = "$TEAM" ] || bad "${f#"$APP"/} team '$t', expected $TEAM"
    done < "$LIST"
    [ "$FAIL" -eq 0 ] && ok "all Mach-O files signed by team $TEAM"
fi

if [ "$FAIL" -eq 0 ]; then echo "BUNDLE CHECK: PASS (static)"; else echo "BUNDLE CHECK: FAIL"; fi
exit "$FAIL"
