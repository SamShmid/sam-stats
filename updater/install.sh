#!/bin/sh
# Installs the Sam-stats updater for the current user, then runs it once
# (which installs Sam-stats itself if it is missing, and removes an old Stats.app).
# usage: sh install.sh
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"
DIR="$HOME/Library/Application Support/Sam-stats Updater"
AGENT="$HOME/Library/LaunchAgents/com.sam.sam-stats-update.plist"
mkdir -p "$DIR" "$HOME/Library/LaunchAgents"
cp "$HERE/sam-stats-update" "$DIR/sam-stats-update"
chmod 755 "$DIR/sam-stats-update"
cat > "$AGENT" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>com.sam.sam-stats-update</string>
<key>ProgramArguments</key><array><string>$DIR/sam-stats-update</string></array>
<key>RunAtLoad</key><true/>
<key>StartCalendarInterval</key><dict><key>Hour</key><integer>10</integer><key>Minute</key><integer>0</integer></dict>
<key>ProcessType</key><string>Background</string>
<key>StandardOutPath</key><string>/dev/null</string>
<key>StandardErrorPath</key><string>$DIR/agent-errors.log</string>
</dict></plist>
PLIST
launchctl bootout "gui/$(id -u)/com.sam.sam-stats-update" 2>/dev/null && sleep 2 || true
launchctl bootstrap "gui/$(id -u)" "$AGENT" || { sleep 3; launchctl bootstrap "gui/$(id -u)" "$AGENT"; }
echo "Sam-stats updater installed: checks at login and every day at 10:00."
echo "Run now by hand: \"$DIR/sam-stats-update\"   (log: $DIR/update.log)"
