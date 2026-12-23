"""Repository hygiene check: secrets, profanity, non-ASCII code and local sandbox paths.

Zero third-party dependencies. Banned words are stored hex-encoded so the checker
itself contains no literal profanity; issue messages never repeat matched secrets.
"""
import argparse
import os
import re
import sys

SKIP_DIRS = {".git", "vendor_cache", "build", "dist", "__pycache__"}

CODE_EXTENSIONS = {
    ".lua", ".c", ".h", ".py", ".mjs", ".js", ".json", ".yml", ".yaml", ".sh",
}

SECRET_PATTERNS = [
    re.compile(r"github_pat_[A-Za-z0-9_]{20,}"),
    re.compile(r"gh[pousr]_[A-Za-z0-9]{20,}"),
    re.compile(r"AKIA[0-9A-Z]{16}"),
    re.compile(r"-----BEGIN [A-Z ]*PRIVATE KEY-----"),
    re.compile(r"x-access-token:[^@\s]+@"),
    re.compile(r"sb_secret_[A-Za-z0-9]{16,}"),
]

_BANNED_WORD_HEX = [
    "6b757277",  # profanity stems, hex-encoded to keep repo text clean
    "7069657264",
    "6a6562",
    "6368756a",
    "68756a",
    "64757061",
    "6475706965",
    "647570656b",
    "676f776e",
    "70697a64",
    "73726163",
    "7372616e6965",
    "7372616e65",
    "63697061",
    "6369706965",
    "6675636b",
    "73686974",
    "6269746368",
    "617373686f6c65",
    "61727365686f6c65",
    "63756e74",
    "77616e6b6572",
    "74776174",
    "636f636b",
    "6469636b",
]

PROFANITY_RE = re.compile(
    "(?<![A-Za-z])(?:"
    + "|".join(re.escape(bytes.fromhex(h).decode("ascii")) for h in _BANNED_WORD_HEX)
    + ")",
    re.IGNORECASE,
)

FORBIDDEN_SUBSTRINGS = [
    "/" + "mnt" + "/" + "agents",
    "ref-" + "arksylab",
    "arkadia-old-" + "sources",
]


def iter_files(root):
    for dirpath, dirnames, filenames in os.walk(root, topdown=True):
        dirnames[:] = sorted(d for d in dirnames if d not in SKIP_DIRS)
        for name in sorted(filenames):
            if name.endswith(".pyc"):
                continue
            full = os.path.join(dirpath, name)
            if os.path.isfile(full):
                yield full


def scan_bytes(rel, raw):
    if b"\x00" in raw[:8192]:
        return []
    issues = []
    ext = os.path.splitext(rel)[1].lower()
    is_code = ext in CODE_EXTENSIONS
    lines = raw.split(b"\n")
    for lineno, line_bytes in enumerate(lines, 1):
        if is_code and any(b >= 128 for b in line_bytes):
            issues.append("%s:%d: non-ascii byte in code file" % (rel, lineno))
            continue
        if any(b < 32 and b not in (9, 13) for b in line_bytes):
            issues.append("%s:%d: control character" % (rel, lineno))
            continue
        line = line_bytes.decode("utf-8", "replace")
        if any(pat.search(line) for pat in SECRET_PATTERNS):
            issues.append("%s:%d: secret token pattern" % (rel, lineno))
            continue
        if PROFANITY_RE.search(line):
            issues.append("%s:%d: profanity pattern" % (rel, lineno))
            continue
        if any(s in line for s in FORBIDDEN_SUBSTRINGS):
            issues.append("%s:%d: forbidden internal path or source name" % (rel, lineno))
            continue
    return issues


SELF_REL = "scripts/check_hygiene.py"


def find_issues(root):
    root = os.path.abspath(root)
    found = []
    for full in iter_files(root):
        rel = os.path.relpath(full, root).replace(os.sep, "/")
        if rel == SELF_REL:
            continue
        with open(full, "rb") as f:
            raw = f.read()
        found.extend(scan_bytes(rel, raw))
    return sorted(found)


def main(argv=None):
    parser = argparse.ArgumentParser(description="Check repository text hygiene.")
    parser.add_argument(
        "--root",
        default=os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
        help="repository root directory",
    )
    args = parser.parse_args(argv)
    issues = find_issues(args.root)
    if issues:
        for item in issues:
            print(item)
        print("Hygiene FAILED: %d issue(s)" % len(issues))
        return 1
    count = sum(1 for _ in iter_files(args.root))
    print("Hygiene OK: %d files checked" % count)
    return 0


if __name__ == "__main__":
    sys.exit(main())
