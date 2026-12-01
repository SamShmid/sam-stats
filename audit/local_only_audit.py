#!/usr/bin/env python3
"""Local-only regression audit. Fails if networking comes back.

The fan-control helper (SMC/Helper, root XPC, local only) is allowed on purpose:
only in the files listed in FAN_HELPER_FILES, and it is still checked for every
network rule like the rest of the code.

Usage: python3 audit/local_only_audit.py [--root PATH]
Stock python3 only; runs on Linux and macOS. Exit 0 = no finding, 1 = findings.

This is a static guard over source, plists, entitlements, the Xcode project and
bundled binaries. It is not proof that a built app sends no traffic; use
docs/RUNTIME_NETWORK_TEST.md for that.
"""
import hashlib, os, plistlib, re, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
if "--root" in sys.argv:
    ROOT = os.path.abspath(sys.argv[sys.argv.index("--root") + 1])
findings = []


def fail(rule, where, detail=""):
    findings.append("%-22s %s%s" % (rule, where, (" :: " + detail.strip()[:140]) if detail else ""))


def files():
    for d, dirs, names in os.walk(ROOT):
        dirs[:] = [x for x in dirs if x not in (".git", "build", "build-test", "dd", "dist", "DerivedData", "xcuserdata")]
        for n in names:
            p = os.path.join(d, n)
            yield os.path.relpath(p, ROOT).replace(os.sep, "/"), p


def text(p):
    with open(p, "rb") as f:
        return f.read().decode("utf-8", "replace")


CODE_EXT = (".swift", ".m", ".mm", ".h", ".c", ".cpp", ".metal")
SCRIPT_EXT = (".sh", ".py", ".rb", ".pl", ".js")

# ---- 1. forbidden APIs in code (comments are stripped first) ----
FORBIDDEN = [
    ("net-api", r"\b(NS)?URLSession\w*|\b(NS)?(Mutable)?URLRequest\b|\bNSURLConnection\b|\bNSURLDownload\b"),
    ("net-api", r"\bNW(Connection|Listener|Browser|PathMonitor|Endpoint|Parameters)\b|\bimport\s+Network\b"),
    ("net-api", r"\bCF(Socket|Stream|ReadStream|WriteStream|Host|HTTP|NetService)\w*|\bCFNetwork\w*"),
    ("net-api", r"\b(getaddrinfo|gethostbyname2?|gethostbyaddr|res_query|DNSService\w+)\s*\("),
    ("net-api", r"(?<![\w.])(socket|connect|sendto|sendmsg|recvfrom|recvmsg|bind|listen|accept)\s*\("),
    ("net-api", r"\bSOCK_(STREAM|DGRAM|RAW)\b|\bIPPROTO_(TCP|UDP|ICMP)\w*"),
    ("net-api", r"\b(NetService|NetServiceBrowser|MCSession|MCPeerID|GKSession)\b|\bimport\s+(MultipeerConnectivity|GameKit|CloudKit|CFNetwork)\b"),
    ("net-api", r"\bWebSocket\w*|\bMQTT\w*|\bServerSentEvent\w*|\bEventSource\b"),
    ("web-engine", r"\bimport\s+WebKit\b|\bWK(WebView|WebsiteDataStore|Navigation)\w*|\bWebView\b|\bSFSafari\w+|\bASWebAuthenticationSession\b"),
    ("web-engine", r"NSAttributedString\s*\(\s*html\b|documentType:\s*\.html|NSHTMLTextDocumentType"),
    ("remote-load", r"\b(Data|String|NSData|NSString|NSImage|NSDictionary|NSArray)\s*\(\s*contentsOf:\s*URL\s*\(\s*string:"),
    ("remote-load", r"\bAsyncImage\b|\bURL\s*\(\s*string:\s*\"(?!x-apple\.systempreferences:)"),
    ("cloud", r"\bCK(Container|Database|Record)\w*|\bNSUbiquitous\w+|\bregisterForRemoteNotifications\b|\bPKPushRegistry\b"),
    ("telemetry", r"\b(Sentry|Firebase|Crashlytics|Sparkle|SUUpdater|SPUUpdater|AppCenter|Bugsnag|Mixpanel|Amplitude|TelemetryDeck|PostHog)\w*"),
    ("priv-helper", r"\bSMJobBless\b|\bSMAppService\s*\.\s*daemon\b|\bNSXPC(Connection|Listener|Interface)\b|\bAuthorization(Create|CopyRights|ExecuteWithPrivileges)\b|kSMRightBlessPrivilegedHelper"),
    ("shell-net", r"\"[^\"\n]*\b(curl|wget|ncat|telnet|sftp|scp|rsync|ping6?|nslookup|traceroute|networkQuality|osascript)\b[^\"\n]*\""),
    ("removed-symbol", r"\b(SystemStats|RemoteType|RemoteAuth|Updater|UpdateWindow|SupportWindow|SupportButtonView|LinkButton|SMCHelper|HelperProtocol|ConnectivityReader|Network_Connectivity|getPublicIP|refreshPublicIP|publicIPState|raddr|ntpSync|ntpServer|requestTime|checkForNewVersion|isNewestVersion)\b"),
]
FORBIDDEN = [(r, re.compile(p)) for r, p in FORBIDDEN]
# Fan control was brought back (Sam, Nov 22 2026). The privileged helper and its
# client may use SMJobBless / SMAppService / NSXPC only in these files.
FAN_HELPER_FILES = {"SMC/Helper/main.swift", "SMC/Helper/protocol.swift", "Kit/helpers.swift",
                    "Modules/Sensors/main.swift", "Modules/Sensors/popup.swift", "Tests/SMC.swift"}
# SMJobBless / SMAppService / NSXPC only in the helper itself and its client in Kit
FAN_HELPER_PRIV_FILES = {"SMC/Helper/main.swift", "SMC/Helper/protocol.swift", "Kit/helpers.swift"}
URL_LITERAL = re.compile(r"\b(?:https?|wss?|ftp|mqtts?|tcp|udp)://", re.I)
# The update check (Sam asked for it, Dec 1 2026) is the app's only network use.
# It lives in this one file; there, and only there, URLSession may be used, and
# only these two URLs may appear: the GitHub API for the latest release of
# SamShmid/sam-stats and that repository's release downloads.
UPDATES_FILE = "Stats/ReleaseUpdates.swift"
UPDATES_URLS = {"https://api.github.com/repos/SamShmid/sam-stats/releases/latest",
                "https://github.com/SamShmid/sam-stats/releases/download/"}
UPDATES_NET = re.compile(r"^(?:NS)?URLSession\w*$|^URLRequest$")
UPDATES_IMPORTS = {"CryptoKit", "Compression"}
UPDATES_TEST = "Tests/ReleaseUpdatesTests.swift"   # its tests may import CryptoKit (to hash fixtures)
UPDATES_TEST_TOOLS = {"/usr/bin/codesign"}   # the tests re-sign an ad-hoc fixture; the app never runs codesign


def strip_comments(src):
    """Blank out // and /* */ comments, keeping strings and line numbers."""
    out = []
    i = 0
    n = len(src)
    in_str = False
    while i < n:
        c = src[i]
        d = src[i:i + 2]
        if in_str:
            out.append(c)
            if c == "\\" and i + 1 < n:
                out.append(src[i + 1])
                i += 2
                continue
            if c == '"' or c == "\n":
                in_str = False
            i += 1
            continue
        if c == '"':
            in_str = True
            out.append(c)
            i += 1
            continue
        if d == "//":
            while i < n and src[i] != "\n":
                i += 1
            continue
        if d == "/*":
            j = src.find("*/", i + 2)
            j = n if j < 0 else j + 2
            out.append("".join(ch if ch == "\n" else " " for ch in src[i:j]))
            i = j
            continue
        out.append(c)
        i += 1
    return "".join(out)


# Exact call sites that may start a subprocess or hand something to another app.
# Any new or changed site must be reviewed and added here on purpose.
SUBPROCESS = re.compile(r"\bProcess\s*\(\s*\)|\bsyncShell\s*\(|\bprocess\s*\(\s*$|\bprocess\s*\(\s*path:|\bNSTask\b|\bposix_spawn\w*\s*\(|\bpopen\s*\(|(?<![\w.])system\s*\(|\bexecv\w*\s*\(|\bNSAppleScript\b|\bNSUserScriptTask\b")
SUBPROCESS_ALLOW = {
    "Kit/helpers.swift": [
        'public func syncShell(_ args: String) -> String {',
        'let task = Process()',
        'public func process(path: String, arguments: [String]) -> String? {',
        'public func process(path: String, arguments: [String], environment: [String: String]? = nil, timeout: TimeInterval) -> String? {',
        'syncShell("ls /Library/PrivilegedHelperTools/").contains(self.id)',
    ],
    "Kit/process.swift": ['_ = syncShell("kill -9 \\(pid)")'],
    "Kit/plugins/SystemKit.swift": [
        'guard let output = process(path: "/usr/sbin/diskutil", arguments: ["info", "-plist", "/"]),',
        'guard let res = process(path: "/usr/sbin/system_profiler", arguments: ["SPDisplaysDataType", "-json"]) else {',
        'guard let output = process(path: "/usr/sbin/diskutil", arguments: ["list", "-plist"]) else {',
        'let infoOutput = process(path: "/usr/sbin/diskutil", arguments: ["info", "-plist", deviceIdentifier]),',
        'if let startupDiskInfo = process(path: "/usr/sbin/diskutil", arguments: ["info", "-plist", "/"]) {',
        'guard let res = process(path: "/usr/sbin/system_profiler", arguments: ["SPMemoryDataType", "-json"]) else {',
        'guard let res = process(path: "/usr/sbin/system_profiler", arguments: ["SPHardwareDataType", "-json"]) else {',
    ],
    "Modules/Battery/readers.swift": ['let task = Process()'],
    # fan helper: uninstall via launchctl, and the bundled smc tool
    "SMC/Helper/main.swift": ['let process = Process()', 'let task = Process()'],
    "Modules/CPU/readers.swift": ['let task = Process()'],
    "Modules/Disk/readers.swift": ['let task = Process()'],
    "Modules/RAM/readers.swift": ['let task = Process()'],
    "Modules/Net/readers.swift": ['guard let output = process(', 'let output = process('],
    # update check: unzip and copy the verified download, Gatekeeper check, relaunch, remove the old LaunchAgent
    "Stats/ReleaseUpdates.swift": ['let unzip = Process()', 'let copy = Process()', 'let spctl = Process()', 'let relaunch = Process()', 'let launchctl = Process()'],
    # its unit tests: build fixture zips, load and inspect a throwaway test LaunchAgent
    "Tests/ReleaseUpdatesTests.swift": ['let p = Process()'],
    "Modules/Bluetooth/readers.swift": [
        'guard let res = process(path: "/usr/sbin/system_profiler", arguments: ["SPBluetoothDataType", "-json"], timeout: 10) else {',
        'guard let res = process(path: "/usr/bin/pmset", arguments: ["-g", "accps", "-xml"], timeout: 10) else { return [] }',
    ],
}
# Absolute tool paths that may appear as string literals in code.
TOOL_PATH = re.compile(r'"(/(?:usr/s?bin|s?bin|opt|usr/local)/[^"\s]*)"')
TOOL_ALLOW = {"/bin/sh", "/bin/ps", "/bin/bash", "/usr/bin/top", "/usr/bin/pmset", "/usr/bin/uptime", "/usr/bin/nettop",
              "/usr/sbin/diskutil", "/usr/sbin/system_profiler", "/bin/launchctl", "/usr/bin/ditto", "/usr/sbin/spctl", "/usr/sbin/smartctl", "/usr/local/bin/smartctl", "/opt/homebrew/bin/smartctl"}
OPEN = re.compile(r"\bNSWorkspace\.shared\.open\w*\s*\(|\bopenURL\b|\bLSOpen\w*\s*\(")
OPEN_ALLOW = {
    "LaunchAtLogin/main.swift": ['NSWorkspace.shared.openApplication(at: NSURL.fileURL(withPath: mainPath), configuration: NSWorkspace.OpenConfiguration(), completionHandler: { _, _ in'],
    "Kit/module/popup.swift": ['NSWorkspace.shared.open([], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())'],
    "Modules/Disk/preview.swift": ['NSWorkspace.shared.open([uri], withApplicationAt: finder, configuration: NSWorkspace.OpenConfiguration())'],
    "Modules/Disk/popup.swift": ['NSWorkspace.shared.open([uri], withApplicationAt: finder, configuration: NSWorkspace.OpenConfiguration())'],
    "Modules/Clock/popup.swift": ['NSWorkspace.shared.open([], withApplicationAt: self.app, configuration: NSWorkspace.OpenConfiguration())'],
    # opens the Location Services pane of System Settings (x-apple.systempreferences), nothing else
    "Modules/Net/readers.swift": ['NSWorkspace.shared.open(url)'],
}
IMPORT = re.compile(r"^\s*(?:@_exported\s+)?import\s+(?:(?:class|struct|func|enum|protocol|var|let|typealias)\s+)?([A-Za-z0-9_]+)", re.M)
IMPORT_ALLOW = {"Cocoa", "AppKit", "Foundation", "Kit", "WidgetKit", "SwiftUI", "XCTest", "SystemConfiguration", "Charts",
                "UserNotifications", "IOKit", "CoreBluetooth", "IOBluetooth", "ServiceManagement", "QuartzCore", "Metal",
                "Darwin", "Security", "CoreWLAN", "CoreLocation", "CoreServices", "Carbon", "CoreGraphics", "CoreFoundation", "Combine", "os",
                "CPU", "GPU", "RAM", "Disk", "Net", "Battery", "Sensors", "Bluetooth", "Clock"}

for rel, p in files():
    if not rel.endswith(CODE_EXT):
        continue
    raw = text(p)
    src = strip_comments(raw)
    lines = src.split("\n")
    for rule, rx in FORBIDDEN:
        for m in rx.finditer(src):
            ln = src.count("\n", 0, m.start()) + 1
            if rel in FAN_HELPER_FILES:
                if rule == "priv-helper" and rel in FAN_HELPER_PRIV_FILES:
                    continue
                if rule == "removed-symbol" and m.group(1) in ("SMCHelper", "HelperProtocol"):
                    continue
                # helper's own XPC bookkeeping method is named accept(), not the socket call
                if rule == "net-api" and rel == "SMC/Helper/main.swift" and "func accept(_ connection: NSXPCConnection)" in lines[ln - 1]:
                    continue
            if rel == UPDATES_FILE:
                if rule == "net-api" and UPDATES_NET.match(m.group(0)):
                    continue
                if rule == "removed-symbol" and lines[ln - 1].strip() == 'static let oldFolder = "Library/Application Support/Sam-stats Updater"':
                    continue
            fail(rule, "%s:%d" % (rel, ln), lines[ln - 1])
    for m in URL_LITERAL.finditer(src):
        ln = src.count("\n", 0, m.start()) + 1
        if rel == UPDATES_FILE:
            lit = re.match(r'[^"\s]*', src[m.start():]).group(0)
            if lit in UPDATES_URLS:
                continue
        fail("url-literal", "%s:%d" % (rel, ln), lines[ln - 1])
    for i, line in enumerate(lines, 1):
        s = line.strip()
        if SUBPROCESS.search(line) and s not in SUBPROCESS_ALLOW.get(rel, []) and not rel.startswith("Tests/"):
            fail("subprocess-site", "%s:%d" % (rel, i), s)
        if OPEN.search(line) and s not in OPEN_ALLOW.get(rel, []):
            fail("open-site", "%s:%d" % (rel, i), s)
        for m in TOOL_PATH.finditer(line):
            if m.group(1) not in TOOL_ALLOW and not (rel == UPDATES_TEST and m.group(1) in UPDATES_TEST_TOOLS):
                fail("tool-path", "%s:%d" % (rel, i), s)
    if rel.endswith(".swift"):
        for m in IMPORT.finditer(src):
            if m.group(1) not in IMPORT_ALLOW and not (rel in (UPDATES_FILE, UPDATES_TEST) and m.group(1) in UPDATES_IMPORTS):
                fail("import", "%s:%d" % (rel, src.count("\n", 0, m.start()) + 1), m.group(0).strip())

if not os.path.exists(os.path.join(ROOT, UPDATES_FILE)):
    fail("updates-file", UPDATES_FILE, "missing; the audit's network exception names this file")

# ---- 2. files and directories that must stay gone; dependency managers ----
GONE = ["Kit/plugins/SystemStats.swift", "Kit/plugins/Updater.swift", "Stats/Views/Update.swift", "Stats/Views/Support.swift",
        "Modules/Remote", "Kit/scripts/install.sh", "Kit/scripts/updater.sh", "Kit/scripts/SMJobBlessUtil.py",
        "Kit/scripts/i18n.py", "Kit/scripts/changelog.py", ".github", "exportOptions.plist",
        "Package.swift", "Package.resolved", "Podfile", "Podfile.lock", "Cartfile", "Cartfile.resolved", ".gitmodules", "Pods", "Carthage"]
for g in GONE:
    if os.path.lexists(os.path.join(ROOT, g)):
        fail("must-not-exist", g)

# ---- 3. plists and entitlements ----
# helper keys are allowed only in these plists
FAN_HELPER_PLIST_KEYS = {
    "Stats/Supporting Files/Info.plist": {"SMPrivilegedExecutables"},
    "SMC/Helper/Info.plist": {"SMAuthorizedClients"},
    "SMC/Helper/Launchd.plist": {"MachServices"},
    "SMC/Helper/eu.exelban.Stats.SMC.Helper.plist": {"MachServices"},
}
PLIST_FORBIDDEN = ["NSAppTransportSecurity", "SMPrivilegedExecutables", "SMAuthorizedClients", "SUFeedURL", "SUPublicEDKey",
                   "CFBundleURLTypes", "NSBonjourServices", "NSLocalNetworkUsageDescription", "UIBackgroundModes",
                   "MachServices", "NSUbiquitousContainers", "WKAppBoundDomains"]
ENTITLEMENTS_ALLOW = {
    "Stats/Supporting Files/Stats.entitlements": {"com.apple.security.cs.disable-library-validation", "com.apple.security.personal-information.location", "com.apple.security.application-groups"},
    "Widgets/Supporting Files/Widgets.entitlements": {"com.apple.security.app-sandbox", "com.apple.security.application-groups"},
    "LaunchAtLogin/LaunchAtLogin.entitlements": {"com.apple.security.app-sandbox"},
}


def walk_keys(o):
    if isinstance(o, dict):
        for k, v in o.items():
            yield k
            for x in walk_keys(v):
                yield x
    elif isinstance(o, list):
        for v in o:
            for x in walk_keys(v):
                yield x


def load_plist(p):
    with open(p, "rb") as f:
        return plistlib.load(f)


for rel, p in files():
    if rel.endswith(".entitlements"):
        try:
            d = load_plist(p)
        except Exception as e:
            fail("plist-parse", rel, str(e))
            continue
        if rel not in ENTITLEMENTS_ALLOW:
            fail("entitlements-file", rel, "unreviewed entitlements file")
            continue
        for k in d:
            if k not in ENTITLEMENTS_ALLOW[rel]:
                fail("entitlement", rel, k)
    elif rel.endswith(".plist"):
        try:
            d = load_plist(p)
        except Exception as e:
            fail("plist-parse", rel, str(e))
            continue
        for k in walk_keys(d):
            if k in PLIST_FORBIDDEN and k not in FAN_HELPER_PLIST_KEYS.get(rel, ()):
                fail("plist-key", rel, k)

# ---- 4. Xcode project ----
SCRIPT_ALLOW = set("""
3cc076c0071b4cbbaf2936aa7eb6974592d194d40914ac87510616e7ca37437f
91c6d6e9055d9dcf85b4464383cf28c7eefbe1b155e7c00abe43d1325ee91932
daefeb68ec621ec8ade7b6d3e1b8cc628c7b6496c72bd55dfc77e3c7b66eeea7
""".split())
PBX = os.path.join(ROOT, "Stats.xcodeproj/project.pbxproj")
if os.path.exists(PBX):
    t = text(PBX)
    L = t.split("\n")
    ID = r"[0-9A-F]{24}"
    objs = {}
    i = 0
    while i < len(L):
        m = re.match(r"^\t\t(" + ID + r")(?: /\*.*?\*/)? = \{(.*\};)?$", L[i])
        if m and m.group(2):
            objs[m.group(1)] = L[i]
            i += 1
            continue
        if m:
            j = i + 1
            while L[j] != "\t\t};":
                j += 1
            objs[m.group(1)] = "\n".join(L[i:j + 1])
            i = j + 1
            continue
        i += 1
    for o, body in objs.items():
        for r in re.findall(ID, body):
            if r not in objs:
                fail("pbx-dangling", "project.pbxproj", "%s referenced by %s" % (r, o))
    root = re.search(r"rootObject = (" + ID + ")", t)
    seen = set()
    todo = [root.group(1)] if root else []
    while todo:
        o = todo.pop()
        if o in seen or o not in objs:
            continue
        seen.add(o)
        todo += re.findall(ID, objs[o])
    for o in sorted(set(objs) - seen):
        fail("pbx-unreachable", "project.pbxproj", o)
    for bad in ("XCRemoteSwiftPackageReference", "XCLocalSwiftPackageReference", "XCSwiftPackageProductDependency",
                "PBXAggregateTarget", "PBXLegacyTarget", "SystemStats", "Updater", "Remote.framework", " install.sh", "updater.sh", "WebKit.framework", "Network.framework",
                "CFNetwork.framework", "CloudKit.framework", "Sparkle"):
        if bad in t:
            fail("pbx-forbidden", "project.pbxproj", bad)
    targets = sorted(re.findall(r"isa = PBXNativeTarget;.*?\n\t\t\tname = \"?([^;\"]+)\"?;", t, re.S))
    want = sorted(["Stats", "LaunchAtLogin", "SMC", "Kit", "CPU", "GPU", "RAM", "Disk", "Net", "Battery", "Sensors",
                   "Bluetooth", "Clock", "Tests", "WidgetsExtension", "Helper"])
    if targets != want:
        fail("pbx-targets", "project.pbxproj", "targets are %s" % targets)
    for s in re.findall(r'shellScript = "((?:[^"\\]|\\.)*)";', t):
        h = hashlib.sha256(s.encode()).hexdigest()
        if h not in SCRIPT_ALLOW:
            fail("pbx-shell-script", "project.pbxproj", "unreviewed build script sha256 %s: %s" % (h, s[:80]))
    fw = set(re.findall(r"path = (?:System/Library/Frameworks/)?([A-Za-z0-9]+\.framework);", t))
    FW_ALLOW = {"WidgetKit.framework", "SwiftUI.framework", "Cocoa.framework", "ServiceManagement.framework", "IOKit.framework",
                "Kit.framework", "CPU.framework", "GPU.framework", "RAM.framework", "Disk.framework", "Net.framework",
                "Battery.framework", "Sensors.framework", "Bluetooth.framework", "Clock.framework"}
    for f in sorted(fw - FW_ALLOW):
        fail("pbx-framework", "project.pbxproj", f)
    for m in re.finditer(r"OTHER_LDFLAGS = ([^;]+);", t):
        if m.group(1).strip() not in ('""', '"-ObjC"', '"-w"'):
            fail("pbx-ldflags", "project.pbxproj", m.group(1))
else:
    fail("pbx-missing", "Stats.xcodeproj/project.pbxproj")
for rel, p in files():
    if rel.endswith(".xcscheme"):
        s = text(p)
        if "ActionContent" in s or "scriptText" in s:
            fail("scheme-script", rel)
        if "5E0C63462FBDB7DE00D9BA3E" in s:
            fail("scheme-removed-target", rel)

# ---- 5. scripts and other text: URLs and download tools only where reviewed ----
URL_FILES_ALLOW = {"README.md", "LICENSE", "Kit/lldb/LICENSE.txt", "Kit/lldb/Snappy-LICENSE.txt", "Kit/scripts/build-leveldb.py"}
NET_TOOL = re.compile(r"\b(curl|wget|git\s+clone|git\s+fetch|git\s+pull|pip3?\s+install|brew\s+install|npm\s+install|gem\s+install|urllib|http\.client|notarytool|altool)\b")
NET_TOOL_ALLOW = {"Kit/scripts/build-leveldb.py"}
for rel, p in files():
    # docs, CI definitions, this audit and the separate updater (updater/) are never part of the app bundle
    if rel.startswith(("docs/", ".forgejo/", "audit/", "updater/")):
        continue
    base = os.path.basename(rel)
    is_script = rel.endswith(SCRIPT_EXT) or base == "Makefile"
    is_text = is_script or base == "LICENSE" or rel.endswith(
        (".md", ".txt", ".yml", ".yaml", ".json", ".strings", ".xliff", ".xcconfig", ".plist", ".entitlements"))
    if not is_text:
        continue
    s = text(p)
    if rel not in URL_FILES_ALLOW:
        for m in re.finditer(r"\bhttps?://[^\s\"'<>)]+", s):
            u = m.group(0)
            if u.startswith(("http://www.apple.com/DTDs/", "http://www.w3.org/", "http://docs.oasis-open.org/xliff/")):
                continue
            if rel == "scripts/verify-bundle.sh" and u in UPDATES_URLS:
                continue
            fail("url-in-file", "%s:%d" % (rel, s.count("\n", 0, m.start()) + 1), u)
    if is_script and rel not in NET_TOOL_ALLOW:
        for m in NET_TOOL.finditer(s):
            fail("script-net-tool", "%s:%d" % (rel, s.count("\n", 0, m.start()) + 1), m.group(0))

# ---- 6. bundled binaries ----
BIN_SHA = {"Kit/lldb/libleveldb.a": "79b673cdbf4cc0c4b73298185ed5d4a44bc19a4eeac95dff8da0bc4833d00456"}
NET_SYMS = [b"_socket\0", b"_connect\0", b"_getaddrinfo\0", b"_gethostbyname\0", b"_sendto\0", b"_recvfrom\0", b"_bind\0",
            b"_listen\0", b"_accept\0", b"_CFSocket", b"_CFStream", b"_CFHost", b"NSURLSession", b"_curl_", b"_SSL_",
            b"_nw_connection", b"_res_query"]
BIN_EXT_OK = (".png", ".jpg", ".jpeg", ".icns", ".pdf", ".tiff", ".gif")
for rel, p in files():
    with open(p, "rb") as f:
        data = f.read()
    if b"\0" not in data[:8192]:
        continue
    if rel in BIN_SHA:
        h = hashlib.sha256(data).hexdigest()
        if h != BIN_SHA[rel]:
            fail("binary-changed", rel, h)
        for sym in NET_SYMS:
            if sym in data:
                fail("binary-net-symbol", rel, sym.decode("ascii", "replace").strip("\0"))
    elif not rel.lower().endswith(BIN_EXT_OK):
        fail("binary-unreviewed", rel)

if findings:
    print("LOCAL-ONLY AUDIT: FAIL (%d finding(s))" % len(set(findings)))
    for f in sorted(set(findings)):
        print("  " + f)
    sys.exit(1)
print("LOCAL-ONLY AUDIT: PASS (static checks only; root %s)" % ROOT)
