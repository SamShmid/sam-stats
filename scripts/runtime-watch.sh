#!/bin/bash
# Launches a built Stats.app and watches its own process tree for sockets.
# Needs no root: uses lsof and nettop on the user's own processes.
# This is a per-process socket watch, not a full packet capture.
# usage: runtime-watch.sh /path/to/Stats.app SECONDS LABEL OUTDIR
set -u
APP="${1:?app}"; SECS="${2:-60}"; LABEL="${3:-run}"; OUT="${4:-.}"
mkdir -p "$OUT"
LOG="$OUT/runtime-$LABEL.log"
: > "$LOG"
say() { echo "$*" | tee -a "$LOG"; }

say "label=$LABEL app=$APP seconds=$SECS start=$(date -u +%FT%TZ)"
/usr/bin/open -n -g "$APP"
sleep 3
PID="$(pgrep -f "$APP/Contents/MacOS/Stats" | head -1)"
if [ -z "$PID" ]; then say "RESULT: app did not start"; exit 2; fi
say "pid=$PID"

HITS=0; SAMPLES=0; END=$(( $(date +%s) + SECS ))
while [ "$(date +%s)" -lt "$END" ]; do
    if ! kill -0 "$PID" 2>/dev/null; then say "RESULT: app exited early"; break; fi
    PIDS="$PID $(pgrep -P "$PID" | tr '\n' ' ')"
    for p in $PIDS; do
        S="$(/usr/sbin/lsof -nP -a -p "$p" -i 2>/dev/null | tail -n +2)"
        if [ -n "$S" ]; then
            HITS=$((HITS+1))
            say "SOCKET pid=$p cmd=$(ps -o comm= -p "$p"): $S"
        fi
    done
    SAMPLES=$((SAMPLES+1))
    sleep 1
done
say "children seen at end: $(pgrep -P "$PID" | while read -r c; do ps -o comm= -p "$c"; done | sort | uniq -c | tr '\n' ';')"
say "nettop snapshot for pid $PID (bytes in/out as counted by macOS for this process):"
/usr/bin/nettop -P -L 1 -x -J bytes_in,bytes_out -p "$PID" 2>&1 | tee -a "$LOG"
ALIVE=no; kill -0 "$PID" 2>/dev/null && ALIVE=yes
say "alive_at_end=$ALIVE samples=$SAMPLES socket_hits=$HITS end=$(date -u +%FT%TZ)"
ls "$HOME/Library/Logs/DiagnosticReports" 2>/dev/null | grep -i "^Stats" | tail -3 | sed 's/^/crashreport: /' | tee -a "$LOG"
/usr/bin/pkill -f "$APP/Contents/MacOS/Stats"
sleep 1
say "stopped"
