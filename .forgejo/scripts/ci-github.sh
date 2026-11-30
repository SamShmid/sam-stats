#!/bin/sh
# Publishes a Forgejo release to the public GitHub copy, SamShmid/sam-stats:
#   1. builds the public source tree for this commit (everything except
#      .forgejo/private/), and refuses to go on if public-scan.py or gitleaks
#      find anything in it, in the release notes or in the commit message;
#   2. pushes that tree as one new commit on GitHub's main (parent: GitHub's
#      current main) plus the same tag name;
#   3. creates the GitHub release with the same notes, the same zip and a
#      SHA256SUMS file: as a draft first, published only once both files are
#      uploaded, so the updater never sees a release without its zip.
#
# Needs GH_RELEASE_TOKEN: a fine-grained GitHub token for SamShmid/sam-stats
# only, Contents read and write (docs/RELEASE_AUTOMATION.md). It is read from
# the environment and handed to git and curl on stdin, never on a command line.
#
# usage: ci-github.sh TAG [--check | --check-zip | --dry-run]
#   --check:     only build and scan the public source tree (runs before anything
#                is built or published, so a tree that fails stops the release).
#   --check-zip: also unpack and scan the zip in dist/ (runs right after
#                packaging, before notarization and before any release exists).
#   --dry-run:   also check the release notes, print what would be pushed and
#                released, change nothing on GitHub (no token needed).
# Without a mode it publishes. It can be re-run for the same tag: a tag already
# on GitHub with the same tree is kept, an existing (draft) release is reused,
# and only missing files are uploaded.
# Run from the repository root.
set -eu

TAG="${1:?usage: ci-github.sh TAG [--check | --check-zip | --dry-run]}"
MODE="${2:-}"
DRY=0
[ -n "$MODE" ] && DRY=1
GH_REPO="SamShmid/sam-stats"
GH_GIT="https://github.com/$GH_REPO.git"
GH_API="https://api.github.com/repos/$GH_REPO"
GH_UPLOADS="https://uploads.github.com/repos/$GH_REPO"
NAME="SamShmid"
EMAIL="87190150+SamShmid@users.noreply.github.com"
PRIVATE=".forgejo/private"

# second gate after the job's own `if`: only a release Sam started goes public
if [ "$DRY" = 0 ] && [ "${RELEASE_ACTOR:-}" != "sam" ]; then
    echo "error: this release was started by '${RELEASE_ACTOR:-unknown}', not sam; not publishing to GitHub"
    exit 1
fi
if [ "$DRY" = 0 ] && [ -z "${GH_RELEASE_TOKEN:-}" ]; then
    echo "error: the Forgejo secret GH_RELEASE_TOKEN is not set, so this release was not copied to GitHub."
    echo "       Create it as described in docs/RELEASE_AUTOMATION.md, then re-run this job."
    exit 1
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
PAT="$PRIVATE/scan-patterns.txt"
[ -f "$PAT" ] || { echo "error: $PAT is missing; refusing to publish without Sam's private name list"; exit 1; }
scan_dir() { python3 scripts/public-scan.py "$1" --patterns "$PAT" && gitleaks dir "$1" --no-banner --redact --exit-code 1; }

# 1. public tree: this commit minus .forgejo/private/, written out exactly as
# stored (no .gitattributes filters, so what is scanned is what is pushed)
GIT_INDEX_FILE="$WORK/index" git read-tree HEAD
GIT_INDEX_FILE="$WORK/index" git rm -r -q --cached --ignore-unmatch "$PRIVATE"
TREE="$(GIT_INDEX_FILE="$WORK/index" git write-tree)"
if git ls-tree -r --name-only "$TREE" | grep -q '\(^\|/\)\.gitattributes$'; then
    echo "error: the tree has a .gitattributes file; the public export does not support it"; exit 1
fi
mkdir "$WORK/export"
GIT_INDEX_FILE="$WORK/index" git checkout-index -a -f --prefix="$WORK/export/"
MSG="$WORK/msg"
printf 'Sam-stats %s\n\nSource of the Sam-stats release %s.\n' "$TAG" "$TAG" > "$MSG"
scan_dir "$WORK/export"
python3 scripts/public-scan.py --stdin --patterns "$PAT" < "$MSG"
if [ "$MODE" = "--check" ]; then
    echo "public tree $TREE for $TAG: clean"
    exit 0
fi

# 2. the zip that will be published: unpacked and scanned like the source
ZIP="$(ls dist/Sam-stats-*.zip)"
[ "$(printf '%s\n' "$ZIP" | wc -l | tr -d ' ')" = 1 ] || { echo "error: expected exactly one zip in dist/"; exit 1; }
ZIPNAME="$(basename "$ZIP")"
SUM="$(shasum -a 256 "$ZIP" | awk '{print $1}')"
mkdir "$WORK/zip"
ditto -x -k "$ZIP" "$WORK/zip"
scan_dir "$WORK/zip"
if [ "$MODE" = "--check-zip" ]; then
    echo "zip $ZIPNAME for $TAG: clean"
    exit 0
fi

NOTES="dist/release-notes.txt"
[ -f "$NOTES" ] || { echo "error: $NOTES missing (ci-publish.sh writes it)"; exit 1; }
grep -q "SHA-256: $SUM" "$NOTES" || { echo "error: release notes do not carry the zip's SHA-256"; exit 1; }
python3 scripts/public-scan.py --stdin --patterns "$PAT" < "$NOTES"
cp "$NOTES" "$WORK/notes.txt"
gitleaks dir "$WORK/notes.txt" --no-banner --redact --exit-code 1

if [ "$DRY" = 1 ]; then
    echo "dry run: would push tree $TREE to $GH_REPO main and tag $TAG, then release $ZIPNAME ($SUM)"
    exit 0
fi

# git asks this helper for the password; the token stays in the environment
export GIT_TERMINAL_PROMPT=0
GHGIT() {
    git -c credential.helper= \
        -c credential.helper='!f() { echo username=x-access-token; echo "password=$GH_RELEASE_TOKEN"; }; f' "$@"
}
# curl reads the auth header from stdin (-K -), not from its arguments
GHCURL() {
    printf 'header = "Authorization: Bearer %s"\n' "$GH_RELEASE_TOKEN" |
        curl -fsS --proto =https -K - -H "Accept: application/vnd.github+json" -H "X-GitHub-Api-Version: 2022-11-28" "$@"
}

# 3. source: one commit on top of GitHub's main (none if the tree is unchanged),
# or keep the tag if an earlier run already pushed this same tree
if [ -n "$(GHGIT ls-remote --tags "$GH_GIT" "refs/tags/$TAG")" ]; then
    GHGIT fetch -q --depth 1 "$GH_GIT" "refs/tags/$TAG"
    [ "$(git rev-parse "FETCH_HEAD^{tree}")" = "$TREE" ] || { echo "error: tag $TAG is already on GitHub with different source; not overwriting it"; exit 1; }
    echo "tag $TAG already on GitHub with this source; keeping it"
else
    GHGIT fetch -q --depth 1 "$GH_GIT" main
    PARENT="$(git rev-parse FETCH_HEAD)"
    if [ "$(git rev-parse "$PARENT^{tree}")" = "$TREE" ]; then
        COMMIT="$PARENT"
    else
        COMMIT="$(GIT_AUTHOR_NAME="$NAME" GIT_AUTHOR_EMAIL="$EMAIL" GIT_COMMITTER_NAME="$NAME" GIT_COMMITTER_EMAIL="$EMAIL" \
            git commit-tree "$TREE" -p "$PARENT" -F "$MSG")"
    fi
    GHGIT push -q --atomic "$GH_GIT" "$COMMIT:refs/heads/main" "$COMMIT:refs/tags/$TAG"
    echo "pushed $COMMIT to $GH_REPO main and tag $TAG"
fi

# 4. release: reuse one for this tag if an earlier run made it (drafts are only
# visible in the list), else create a draft; upload missing files; publish
GHCURL "$GH_API/releases?per_page=100" > "$WORK/releases.json"
ID="$(python3 -c 'import json,sys; print(next((str(r["id"]) for r in json.load(open(sys.argv[1])) if r.get("tag_name") == sys.argv[2]), ""))' "$WORK/releases.json" "$TAG")"
if [ -z "$ID" ]; then
    JSON="$(python3 -c 'import json,sys; print(json.dumps({"tag_name": sys.argv[1], "name": sys.argv[1], "body": open(sys.argv[2]).read(), "draft": True, "prerelease": False}))' "$TAG" "$NOTES")"
    ID="$(GHCURL -X POST "$GH_API/releases" -H "Content-Type: application/json" --data "$JSON" \
        | python3 -c 'import json,sys; print(json.load(sys.stdin)["id"])')"
    echo "created draft release $ID"
else
    # the existing release must describe this very zip
    GHCURL "$GH_API/releases/$ID" | python3 -c 'import json,sys; sys.exit(0 if ("SHA-256: " + sys.argv[1]) in (json.load(sys.stdin).get("body") or "") else 1)' "$SUM" \
        || { echo "error: release $TAG on GitHub has a different SHA-256 in its notes; not touching it"; exit 1; }
    echo "reusing release $ID"
fi
GHCURL "$GH_API/releases/$ID/assets?per_page=100" > "$WORK/assets.json"
have() { python3 -c 'import json,sys; sys.exit(0 if any(a.get("name") == sys.argv[2] and a.get("state") == "uploaded" for a in json.load(open(sys.argv[1]))) else 1)' "$WORK/assets.json" "$1"; }
# a half-finished upload from an earlier run blocks the name; remove it first
for AID in $(python3 -c 'import json,sys; print(" ".join(str(a["id"]) for a in json.load(open(sys.argv[1])) if a.get("state") != "uploaded"))' "$WORK/assets.json"); do
    GHCURL -X DELETE "$GH_API/releases/assets/$AID" >/dev/null
done
printf '%s  %s\n' "$SUM" "$ZIPNAME" > "$WORK/SHA256SUMS"
have "$ZIPNAME" || GHCURL -X POST "$GH_UPLOADS/releases/$ID/assets?name=$ZIPNAME" -H "Content-Type: application/zip" --data-binary "@$ZIP" >/dev/null
have SHA256SUMS || GHCURL -X POST "$GH_UPLOADS/releases/$ID/assets?name=SHA256SUMS" -H "Content-Type: text/plain" --data-binary "@$WORK/SHA256SUMS" >/dev/null
# publish only a draft: re-running an older tag must not make it "latest" again
if GHCURL "$GH_API/releases/$ID" | python3 -c 'import json,sys; sys.exit(0 if json.load(sys.stdin).get("draft") else 1)'; then
    GHCURL -X PATCH "$GH_API/releases/$ID" -H "Content-Type: application/json" --data '{"draft": false, "make_latest": "true"}' >/dev/null
fi
echo "released $TAG on GitHub ($SUM)"
