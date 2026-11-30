#!/bin/sh
# Notarizes and staples the release, using a notarytool keychain profile on the
# runner Mac (NOTARY_PROFILE). Fails the release if notarization does not work.
# This talks to Apple from the build machine. The shipped app itself never does.
set -eu

APP="build/Build/Products/Release/Sam-stats.app"
ZIP="$(ls dist/Sam-stats-*.zip | head -1)"
PROFILE="${NOTARY_PROFILE:-stats-notary}"

if ! xcrun notarytool history --keychain-profile "$PROFILE" >/dev/null 2>&1; then
    echo "error: notarytool profile '$PROFILE' missing or rejected by Apple; not publishing"
    exit 1
fi

xcrun notarytool submit "$ZIP" --keychain-profile "$PROFILE" --wait --timeout 30m
xcrun stapler staple "$APP"
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"
spctl -a -t exec -vv "$APP"
touch dist/.notarized
shasum -a 256 "$ZIP"
