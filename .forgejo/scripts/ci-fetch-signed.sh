#!/bin/sh
# Fetches the app that the shared signing service (Forgejo repository
# apple-release) signed with Developer ID, notarized and stapled for this
# commit, checks it, and puts it in dist/ as Sam-stats-<version>.zip for the
# publish steps. Nothing here signs anything or uses a keychain.
# The signing host (user@address) is in .forgejo/private/sign-host, which never
# goes to GitHub; SIGN_HOST overrides it.
# usage: ci-fetch-signed.sh TAG COMMIT     (TAG is local-v<version>-<build>)
set -eu

TAG="${1:?usage: ci-fetch-signed.sh TAG COMMIT}"
COMMIT="${2:?usage: ci-fetch-signed.sh TAG COMMIT}"
TEAM="YDVVF4HW49"
BUNDLE_ID="eu.exelban.Stats"
# the same requirement the app's update check applies (Stats/ReleaseUpdates.swift)
REQ='anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = "YDVVF4HW49" and notarized'

VERSION="$(printf '%s' "$TAG" | sed -n 's/^local-v\([0-9][0-9A-Za-z.]*\)-[0-9][0-9]*$/\1/p')"
BUILD="$(printf '%s' "$TAG" | sed -n 's/^local-v[0-9][0-9A-Za-z.]*-\([0-9][0-9]*\)$/\1/p')"
[ -n "$VERSION" ] && [ -n "$BUILD" ] || { echo "error: tag $TAG is not local-v<version>-<build> (the update check would ignore it)"; exit 1; }
printf '%s' "$COMMIT" | grep -Eq '^[0-9a-f]{40}$' || { echo "error: $COMMIT is not a full commit id"; exit 1; }
HOST="${SIGN_HOST:-$(sed -n '/^[^#]/{p;q;}' .forgejo/private/sign-host 2>/dev/null || true)}"
[ -n "$HOST" ] || { echo "error: no signing host (.forgejo/private/sign-host)"; exit 1; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
NAME="samstats-$COMMIT.zip"
if ! scp -q -o BatchMode=yes -o ConnectTimeout=20 "$HOST:apple-sign/outgoing/$NAME" "$WORK/$NAME"; then
    echo "error: no signed zip $NAME on the signing host."
    echo "       Run send.sh and the release line first: in apple-release, SAMSTATS_BUILD=$BUILD ./send.sh samstats $COMMIT,"
    echo "       then have the printed release line approved and wait until its log says Stapled. Then re-run this job."
    exit 1
fi
echo "fetched $NAME, SHA-256 $(shasum -a 256 "$WORK/$NAME" | awk '{print $1}')"

mkdir "$WORK/x"
ditto -x -k "$WORK/$NAME" "$WORK/x"
[ "$(ls "$WORK/x")" = "Sam-stats.app" ] || { echo "error: the zip must hold only Sam-stats.app"; exit 1; }
APP="$WORK/x/Sam-stats.app"
INFO="$APP/Contents/Info.plist"
plist() { /usr/libexec/PlistBuddy -c "Print :$1" "$INFO" 2>/dev/null || true; }

FAIL=0
check() { if [ "$2" = "$3" ]; then echo "ok:   $1 $2"; else echo "FAIL: $1 is '$2', expected '$3'"; FAIL=1; fi; }
check "bundle id" "$(plist CFBundleIdentifier)" "$BUNDLE_ID"
check "version (CFBundleShortVersionString)" "$(plist CFBundleShortVersionString)" "$VERSION"
check "build number (SamStatsBuild)" "$(plist SamStatsBuild)" "$BUILD"
check "team" "$(codesign -dv "$APP" 2>&1 | sed -n 's/^TeamIdentifier=//p')" "$TEAM"
if codesign --verify --deep --strict -R="$REQ" "$APP"; then echo "ok:   codesign --verify --deep --strict, Developer ID of $TEAM, notarized"; else echo "FAIL: codesign verify"; FAIL=1; fi
SP="$(spctl -a -t exec -vv "$APP" 2>&1 || true)"
printf '%s\n' "$SP" | sed 's/^/spctl: /'
if printf '%s\n' "$SP" | grep -qx 'source=Notarized Developer ID'; then echo "ok:   Gatekeeper: Notarized Developer ID"; else echo "FAIL: Gatekeeper does not accept it as notarized"; FAIL=1; fi
if xcrun stapler validate "$APP"; then echo "ok:   ticket stapled"; else echo "FAIL: stapler validate"; FAIL=1; fi
sh scripts/verify-bundle.sh "$APP" || FAIL=1
[ "$FAIL" -eq 0 ] || { echo "error: the signed zip for $TAG failed its checks; not publishing"; exit 1; }

# published as fetched, so its SHA-256 is the one the signing log names
mkdir -p dist
rm -f dist/Sam-stats-*.zip
cp "$WORK/$NAME" "dist/Sam-stats-$VERSION.zip"
shasum -a 256 "dist/Sam-stats-$VERSION.zip"
