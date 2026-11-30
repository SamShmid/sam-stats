#!/usr/bin/env python3
"""Check that a source tree is fit for the public GitHub copy of Sam-stats.

Fails if any file contains a private network address, a tailnet name, a macOS
home path, a key or token, or one of the names listed in the optional patterns
file (one case-insensitive regular expression per line, # for comments).
Prints where each finding is and which rule it broke, never the matched text.
Binary files are read as bytes and as UTF-16; compressed content (zip, PNG
text chunks, asset catalogs) is not unpacked, so release zips are unpacked
before they are scanned (ci-github.sh does that).

usage: public-scan.py DIR [--patterns FILE]
       public-scan.py --stdin [--patterns FILE]     (scan text such as a commit message)
Exit 0 = clean, 1 = findings, 2 = usage error. Stock python3 only.
"""
import os, re, sys

GENERIC = [
    ("tailnet-name", r"\.ts\.net\b"),
    ("tailnet-ipv6", r"(?i)\bfd7a:115c:a1e0:"),
    ("cgnat-ip", r"(?<![\d.])100\.(?:6[4-9]|[7-9]\d|1[01]\d|12[0-7])\.\d{1,3}\.\d{1,3}(?![\d.])"),
    ("private-ip", r"(?<![\d.])(?:10\.\d{1,3}|172\.(?:1[6-9]|2\d|3[01])|192\.168)\.\d{1,3}\.\d{1,3}(?![\d.])"),
    ("mac-home-path", r"/Users/(?!\$)[A-Za-z0-9._-]+"),
    ("linux-home-path", r"/home/[a-z_][a-z0-9_-]*"),
    ("private-key", r"-----BEGIN [A-Z ]*PRIVATE KEY-----"),
    ("github-token", r"\b(?:ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]{30,}|\bgithub_pat_[A-Za-z0-9_]{30,}"),
    ("slack-token", r"\bxox[abprs]-[A-Za-z0-9-]{10,}"),
    ("aws-key", r"\bAKIA[0-9A-Z]{16}\b"),
]
# placeholders that ship in upstream Stats (example address in the Network widget preview)
ALLOW = {("private-ip", "192.168.0.1")}


def load(argv):
    rules = [(n, re.compile(p)) for n, p in GENERIC]
    if "--patterns" in argv:
        path = argv[argv.index("--patterns") + 1]
        with open(path, encoding="utf-8") as f:
            for i, line in enumerate(f, 1):
                line = line.strip()
                if line and not line.startswith("#"):
                    rules.append(("private-name#%d" % i, re.compile(line, re.I)))
    return rules


def scan_text(label, text, rules, out):
    for name, rx in rules:
        for m in rx.finditer(text):
            if (name, m.group(0)) in ALLOW:
                continue
            out.append("%s:%d %s" % (label, text.count("\n", 0, m.start()) + 1, name))


def main(argv):
    if len(argv) < 2:
        print(__doc__)
        return 2
    rules = load(argv)
    out = []
    if argv[1] == "--stdin":
        scan_text("<stdin>", sys.stdin.read(), rules, out)
    else:
        root = argv[1]
        if not os.path.isdir(root):
            print("error: %s is not a directory" % root)
            return 2
        n = 0
        for d, dirs, names in os.walk(root):
            dirs[:] = [x for x in dirs if x != ".git"]
            for x in dirs:
                q = os.path.join(d, x)
                scan_text(os.path.relpath(q, root) + " (name)", os.path.relpath(q, root), rules, out)
                if os.path.islink(q):  # os.walk does not descend into linked directories
                    scan_text(os.path.relpath(q, root) + " (link)", os.readlink(q), rules, out)
            for name in names:
                p = os.path.join(d, name)
                rel = os.path.relpath(p, root)
                scan_text(rel + " (name)", rel, rules, out)
                if os.path.islink(p):
                    scan_text(rel + " (link)", os.readlink(p), rules, out)
                    continue
                with open(p, "rb") as f:
                    data = f.read()
                # binaries are scanned too, byte for byte, and as UTF-16 (strings files, resources)
                scan_text(rel, data.decode("latin-1"), rules, out)
                for enc in ("utf-16-le", "utf-16-be"):
                    for shift in (0, 1):
                        scan_text(rel + " (" + enc + ")", data[shift:].decode(enc, "ignore"), rules, out)
                n += 1
        print("public-scan: %d files under %s" % (n, root))
    if out:
        print("PUBLIC SCAN: FAIL (%d finding(s))" % len(out))
        for line in sorted(set(out)):
            print("  " + line)
        return 1
    print("PUBLIC SCAN: PASS")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
