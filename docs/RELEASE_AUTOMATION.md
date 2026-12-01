# Release automation

## Updates

- Upstream's updater (its servers, upstream's GitHub, DMG self-install) was deleted and the audit fails the build if it returns.
- The app checks for updates itself (`Stats/ReleaseUpdates.swift`): at launch and every 24 hours, against the latest release of the public GitHub repository `SamShmid/sam-stats`. It downloads the zip from that release and checks SHA-256, zip paths, Developer ID team, notarization, bundle id and build number before installing. That is why a release must carry the zip and the `SHA-256:` line in its notes, and why the tag's build number must go up.
- The separate updater (`updater/`, a per-user LaunchAgent) did this before; the switch-over release removes it from Sam's Mac on first launch, and the next release deletes `updater/` and the private mirror it read from.

## Where things run

- Source of truth: the Forgejo repository (`local-only` branch). Changes land there through pull requests.
- Builds and releases: `.forgejo/workflows/release.yml`, on Sam's Mac runner (label `macos`, registered to this repository only). It runs inside Sam's logged-in session, so `codesign` uses the Developer ID identity in his login keychain and `notarytool` uses the keychain profile `stats-notary`. No certificate or Apple key is stored as a secret.
- `.forgejo/workflows/build.yml`: audit, sensor tests and an unsigned build on every push to `local-only`.
- Public copy: GitHub `SamShmid/sam-stats`. It gets a cleaned copy of the source and the same releases. Nothing is ever pushed there by hand after the first import.

## A release, step by step

Push a tag `local-v<version>-<build>`, for example `local-v3.1.2-8` (the build number must be higher than the last one; the app's update check compares it).

1. Checkout of that commit (plain git, no marketplace actions).
2. `make audit test-smc build`.
3. `ci-github.sh <tag> --check`: builds the public source tree (the commit minus `.forgejo/private/`) and scans it with `scripts/public-scan.py` and `gitleaks`. If anything is found, the release stops here and nothing is published anywhere.
4. Stamp the build number into the app (`SamStatsBuild`), sign with Developer ID, verify the bundle, zip.
5. `ci-github.sh <tag> --check-zip`: unpacks the zip and scans every file in it the same way (the Makefile keeps build paths out of the binaries: `#file` is `Module/File.swift` and debug symbols are stripped, they stay in the dSYMs). A finding stops the release.
6. Notarize and staple.
7. `ci-publish.sh`: Forgejo release with the zip; its notes carry the SHA-256 (also written to `dist/release-notes.txt`).
8. `ci-github.sh <tag>`: scans again (tree, zip, notes, commit message), pushes the public tree as one commit on GitHub `main` plus the same tag, creates the GitHub release as a draft with the same notes, uploads the zip and a `SHA256SUMS` file, then publishes it as the latest release. The app's update check sees it only after both files are there.

Re-running a release job is safe: `ci-publish.sh` keeps an existing Forgejo release and downloads its zip in place of the one just rebuilt, and `ci-github.sh` keeps a tag already on GitHub if it holds the same source, reuses an existing (draft) release whose notes carry the same SHA-256, and uploads only missing files.

## What never goes to GitHub

Nothing published on GitHub may contain tailnet addresses, `ts.net` names, internal hostnames, private IPs, ports of Sam's machines, his macOS user name or paths, or any secret, in files or history.

- The GitHub history is upstream's public history up to the base release, then one commit per Sam-stats release, each made from a scanned tree. Forgejo commits, their messages and authors are never pushed to GitHub.
- `.forgejo/private/` stays on Forgejo. `scan-patterns.txt` there lists Sam's internal names; `public-scan.py` adds them to its generic rules (CGNAT and private IPv4, tailnet DNS names, home paths, keys and tokens).

## The GitHub token (one-time setup, done by Sam)

The GitHub step needs a token that can write to `SamShmid/sam-stats` and nothing else.

1. On github.com, signed in as SamShmid: profile picture, Settings, Developer settings, Personal access tokens, Fine-grained tokens, Generate new token.
2. Token name: `sam-stats releases from Forgejo`. Resource owner: SamShmid. Expiration: your choice (note the date; releases fail with a clear message once it expires).
3. Repository access: Only select repositories, then pick `SamShmid/sam-stats`.
4. Permissions, Repository permissions: Contents, Read and write. Leave everything else at No access (Metadata, Read-only is added automatically).
5. Generate token and copy it.
6. On Forgejo: repository `sam/stats-local-only`, Settings, Actions, Secrets, Add secret. Name `GH_RELEASE_TOKEN`, value: the token. Save.

Until that secret exists, a release still appears on Forgejo but the GitHub step fails with "the Forgejo secret GH_RELEASE_TOKEN is not set", so the job shows red. Re-run the job after adding the secret; it reuses the Forgejo release and its zip.

The token is read from the environment and passed to `git` (credential helper) and `curl` (config on stdin), never on a command line, and Forgejo masks it in logs.

## Rules

- Only Sam may release. Other collaborators with write access (agents) can push tags, and a release ends up signed, notarized, on public GitHub and installed by the app's update check on Sam's Macs. Two gates in code: the release job runs only `if: github.actor == 'sam' && github.actor == github.repository_owner`, and `ci-github.sh` refuses to publish unless `RELEASE_ACTOR` is `sam`.
- Third gate, a repository setting Sam sets himself: Forgejo, `sam/stats-local-only`, Settings, Tags, protected tag: Tag name or pattern `local-v*`, Allowed to create: user `sam` only (no teams, no other users). Save. Then nobody else can push such a tag at all.
- Tokens are scoped to the step that needs them: `RELEASE_TOKEN` only on the Forgejo publish step, `GH_RELEASE_TOKEN` only on the GitHub step.
- Forks and pull requests never reach the release workflow or its secrets.
- Bringing in upstream changes is a manual, reviewed merge. After the merge the audit must pass again; upstream reintroduces removed code in nearly every release.
