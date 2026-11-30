# Runtime network test

Static checks cannot prove an app sends nothing. This is the procedure for watching a real build. It has two levels.

## Level 1: per-process socket watch (no administrator rights)

`scripts/runtime-watch.sh` launches the app, then once per second lists every internet socket owned by the app process and its child processes with `lsof`, and takes a `nettop` byte count for the process at the end.

```
sh scripts/runtime-watch.sh "$PWD/build/Build/Products/Release/Sam-stats.app" 45  first-launch  receipts
sh scripts/runtime-watch.sh "$PWD/build/Build/Products/Release/Sam-stats.app" 150 modules-running receipts
log show --last 10m --style compact --predicate 'process == "Stats"' > receipts/oslog.txt
grep -ciE 'nw_connection|nw_endpoint|nw_resolver|getaddrinfo|dnssd|tcp_|tls|http|CFNetwork|NSURL' receipts/oslog.txt
```

Pass: `socket_hits=0`, `alive_at_end=yes`, the grep prints `0`.

Limits: sampling once per second can miss a socket that lives for less than a second, and it does not see traffic that a system daemon sends on the app's behalf. The system log search covers part of that gap, because Apple's network stack logs connection setup for the calling process.

Expected and harmless log lines: `nw_path_evaluator_start` and `networkd_settings_read_from_file_locked`. They come from the local reachability flag watcher (link up or down) and open no connection.

## Level 2: packet capture (administrator rights, run by a person)

This needs `sudo` and a quiet machine, so it is not automated.

1. Quit other apps where practical. Note the active interface: `route -n get default | grep interface`.
2. Start a capture tagged with process names, on all interfaces:

```
sudo tcpdump -i pktap,all -k NP -w /tmp/stats-capture.pcapng
```

3. In another terminal, start from a clean state so the first-launch path runs:

```
defaults delete eu.exelban.Stats 2>/dev/null
open -n /Applications/Sam-stats.app
```

4. Walk through these phases, about two minutes each, and note the clock time for each:
   - first launch: the setup assistant, click through to the end
   - idle: do nothing
   - settings: open Settings, visit every module page, toggle a few options, open the Network module's text widget help
   - ordinary viewing: click each menu bar widget, leave each popup open for a few seconds, open the Network popup and the Sensors popup
   - Wi-Fi name: press the Location button in the Network popup once
   - quit and relaunch
5. Stop the capture with Ctrl-C and list packets attributed to the app or its children:

```
tcpdump -r /tmp/stats-capture.pcapng -k NP -n 2>/dev/null | grep -E "proc (Stats|WidgetsExtension|LaunchAtLogin|nettop|top|pmset|uptime|ps|diskutil|system_profiler|sh):" | head -50
```

Pass: no lines. Any line is a finding; keep the capture.

6. Cross-check by destination, in case attribution is missing. These names must not appear in DNS queries during the test window: `mac-stats.com`, `system-stats.com`, `api.github.com`, `pool.ntp.org`. There must be no ICMP echo to `1.1.1.1` and no connection to `google.com` that lines up with the app's activity.

```
tcpdump -r /tmp/stats-capture.pcapng -n 2>/dev/null | grep -E "mac-stats|system-stats|api\.github|ntp\.org|ICMP echo request" | head
```

Other processes on the Mac will produce traffic of their own. Only traffic attributed to the app, its extension or its child processes counts.

## An enforced block, if wanted

The main app cannot use the App Sandbox (sensor and process readers would stop working), so there is no built-in switch that forbids networking for it. A per-app outbound rule in a firewall such as Little Snitch or LuLu, set to deny `Stats.app`, gives an enforced block that is independent of this code. That is optional and was not tested here.
