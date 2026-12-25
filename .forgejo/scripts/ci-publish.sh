#!/bin/sh
# Creates a release on the same Forgejo instance and uploads the zip, and writes
# its notes to dist/release-notes.txt for the GitHub copy (ci-github.sh).
# If a release for this tag already exists (the job is being re-run, for example
# after adding the GitHub token), it is kept: its zip is downloaded into dist/ in
# place of the one just fetched, so Forgejo and GitHub publish the same bytes.
# Needs RELEASE_TOKEN: the job's own token, or a token limited to this repository.
# The token goes to curl on stdin (-K -), never on its command line.
set -eu

SERVER="${1:?server url}"
REPO="${2:?owner/repo}"
TAG="${3:?tag}"
: "${RELEASE_TOKEN:?RELEASE_TOKEN is required to publish}"

API="$SERVER/api/v1/repos/$REPO"
FJ() {
    printf 'header = "Authorization: token %s"\n' "$RELEASE_TOKEN" | curl -fsS -K - "$@"
}

ZIP="$(ls dist/Sam-stats-*.zip)"
[ "$(printf '%s\n' "$ZIP" | wc -l | tr -d ' ')" = 1 ] || { echo "error: expected exactly one zip in dist/"; exit 1; }

# re-run: reuse the existing release and its zip
if EXISTING="$(FJ "$API/releases/tags/$TAG" 2>/dev/null)"; then
    printf '%s' "$EXISTING" > dist/existing-release.json
    URL="$(/usr/bin/python3 -c 'import json,sys; r=json.load(open(sys.argv[1])); a=[x for x in r["assets"] if x["name"] == sys.argv[2]]; print(a[0]["browser_download_url"] if a else "")' dist/existing-release.json "$(basename "$ZIP")")"
    WANT="$(/usr/bin/python3 -c 'import json,re,sys; m=re.search(r"SHA-256: ([0-9a-f]{64})", json.load(open(sys.argv[1])).get("body") or ""); print(m.group(1) if m else "")' dist/existing-release.json)"
    [ -n "$URL" ] && [ -n "$WANT" ] || { echo "error: release $TAG exists on Forgejo without its zip or checksum; fix it by hand"; exit 1; }
    FJ -L -o "$ZIP.download" "$URL"
    [ "$(shasum -a 256 "$ZIP.download" | awk '{print $1}')" = "$WANT" ] || { echo "error: the zip on Forgejo does not match its published SHA-256"; exit 1; }
    mv "$ZIP.download" "$ZIP"
    /usr/bin/python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["body"])' dist/existing-release.json > dist/release-notes.txt
    rm -f dist/existing-release.json
    echo "release $TAG already on Forgejo; reusing its zip ($WANT)"
    exit 0
fi

SUM="$(shasum -a 256 "$ZIP" | awk '{print $1}')"
# ci-fetch-signed.sh put only a zip it checked as signed, notarized and stapled in dist/
KIND="Developer ID signed and notarized by Apple."
BODY="$(printf 'Sam-stats: local-only build of Stats. Its only outbound connection is its own update check against the GitHub releases of SamShmid/sam-stats (Settings, Updates; can be turned off).\n\n%s\n\nSHA-256: %s' "$KIND" "$SUM")"
if [ "$TAG" = "local-v3.1.2-13" ]; then
    BODY="$(printf '%s\n\n%s\n\n%s' \
        'Combined widgets now leave room for other menu bar items. Put your favorites first in Dashboard. If nothing fits, open Sam-stats from Applications and turn on Always show all widgets in Settings to request the full width.' \
        'This update also fixes overlapping widgets, extra Clock spacing, battery charging power, CPU and fan readings, overlapping disk checks and storage used by stale history.' \
        "$BODY")"
fi
if [ "$TAG" = "local-v3.1.2-15" ]; then
    BODY="$(printf '%s\n\n%s' \
        'Combined widgets now have consistent spacing automatically. Fixes a bug that could hide the entire group on crowded menu bars. Turn off Always show all widgets and put your most important widget first in Dashboard. Sam-stats keeps that widget in the bar and brings the others back as space opens up.' \
        "$BODY")"
fi
if [ "$TAG" = "local-v3.1.2-16" ]; then
    BODY="$(printf '%s\n\n%s' \
        'Clicking Sam-stats in the Dock brings the dashboard or your current settings to the front, even right after launch or when minimized.' \
        "$BODY")"
fi
if [ "$TAG" = "local-v3.1.2-17" ] || [ "$TAG" = "local-v3.1.3-18" ]; then
    BODY="$(printf '%s\n\n%s' \
        'Show icon in dock now keeps Sam-stats in the Dock after you close the window and after background launches. If macOS hides the full menu bar group, Sam-stats now shrinks it even with Always show all widgets enabled. Your widget order stays the same.' \
        "$BODY")"
fi
# the GitHub copy of the release (ci-github.sh) uses the same notes
printf '%s\n' "$BODY" > dist/release-notes.txt
JSON="$(/usr/bin/python3 -c 'import json,sys; print(json.dumps({"tag_name": sys.argv[1], "name": sys.argv[1], "body": sys.argv[2], "prerelease": True}))' "$TAG" "$BODY")"

ID="$(FJ -X POST "$API/releases" -H "Content-Type: application/json" --data "$JSON" \
    | /usr/bin/python3 -c 'import json,sys; print(json.load(sys.stdin)["id"])')"
FJ -X POST "$API/releases/$ID/assets?name=$(basename "$ZIP")" -F "attachment=@$ZIP" >/dev/null
echo "released $TAG ($SUM)"
