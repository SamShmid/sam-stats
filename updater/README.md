# Sam-stats updater (being retired)

Sam-stats now checks for updates itself (`Stats/ReleaseUpdates.swift`). The first
release with that check removes this updater from the Mac on first launch
(launchctl bootout and disable, files to the Trash). This folder is deleted in the
release after that. What follows describes the old updater.

Before the in-app check, Sam-stats itself never went online. This separate updater did, only to GitHub:
it reads the latest release of `SamShmid/sam-stats` from api.github.com and
downloads that release's zip from github.com.

- `install.sh` installs `sam-stats-update` for the current user plus a LaunchAgent
  (at login and daily at 10:00), then runs it once.
- `sam-stats-update` reads the latest release, compares its build number
  (`SamStatsBuild` in Info.plist, stamped by CI from the tag `local-v<ver>-<build>`)
  with the installed one, downloads the zip (only from
  `https://github.com/SamShmid/sam-stats/releases/download/`), checks its SHA-256
  against the one in the release notes, the Developer ID team (YDVVF4HW49) and
  Apple notarization, then quits Sam-stats, swaps `/Applications/Sam-stats.app`
  in place and reopens it. An old `/Applications/Stats.app` is moved to the Trash
  only if it is Sam's own build (team YDVVF4HW49 or a `SamStatsBuild` key); a
  genuine upstream Stats is left alone.
  `--check` only reports. Drafts and pre-releases are ignored.
- What gets installed is decided by the checksum, signature, notarization,
  bundle id and build checks, not by the transport.
- An updater installed before the move to GitHub keeps using its old source
  until `sh updater/install.sh` is run again on that Mac.
- Remove: `launchctl bootout gui/$(id -u)/com.sam.sam-stats-update`, then delete
  `~/Library/LaunchAgents/com.sam.sam-stats-update.plist` and
  `~/Library/Application Support/Sam-stats Updater`.
