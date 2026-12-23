#!/usr/bin/env python3
"""Deterministic .mpackage build for arkadia_mudlet_arksylab (KONWENCJE section 2).

Fixed asset names without version: arkadia_mudlet_arksylab.mpackage and .xml.
Sorted entries, fixed date 1980-01-01, fixed POSIX file attributes, ZIP_DEFLATED,
no 'created' field in config.lua. --check proves two builds have identical SHA-256.
"""
import argparse
import hashlib
import os
import re
import stat
import tempfile
import zipfile

import build_xml
from validate_xml import validate_xml_bytes

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT_DIR = os.path.join(ROOT, "dist")
PACKAGE = "arkadia_mudlet_arksylab"
TITLE = "ArkSylab"
DESCRIPTION = (
    "Wtyczka do gry Arkadia MUD (arkadia.rpg.pl): szyfrowana mowa ArkSylab. "
    "ArkSylab speech encryption plugin for Arkadia MUD."
)
FIXED_DATE = (1980, 1, 1, 0, 0, 0)


def plugin_version():
    with open(os.path.join(ROOT, "src", "arksylab", "version.lua"), encoding="ascii") as f:
        m = re.search(r'local ARKSYLAB_VERSION = "([^"]+)"', f.read())
    if not m:
        raise SystemExit("ERROR: ARKSYLAB_VERSION missing in version.lua")
    return m.group(1)


def config_lua(version):
    return (
        'mpackage = "' + PACKAGE + '"\n'
        + 'title = "' + TITLE + '"\n'
        + 'author = "Isithunzi000"\n'
        + 'version = "' + version + '"\n'
        + 'description = "' + DESCRIPTION + '"\n'
    )


def write_entry(zf, arcname, data, mode=0o644):
    zi = zipfile.ZipInfo(arcname, date_time=FIXED_DATE)
    zi.create_system = 3
    zi.external_attr = (stat.S_IFREG | mode) << 16
    zi.compress_type = zipfile.ZIP_DEFLATED
    zf.writestr(zi, data)


def sha256_bytes(data):
    return hashlib.sha256(data).hexdigest()


def inspect_zip(path):
    with zipfile.ZipFile(path) as zf:
        names = zf.namelist()
        expected = sorted(["config.lua", build_xml.XML_NAME, "LICENSE"])
        if names != expected:
            raise SystemExit("ERROR: unexpected zip entries: %r" % names)
        if zf.testzip() is not None:
            raise SystemExit("ERROR: zip CRC check failed")
        cfg = zf.read("config.lua").decode("ascii")
        if re.search(r"^created\s*=", cfg, re.MULTILINE):
            raise SystemExit("ERROR: config.lua contains created field")
        if ('mpackage = "' + PACKAGE + '"') not in cfg:
            raise SystemExit("ERROR: config.lua mpackage mismatch")
    return True


def build_zip(out_dir=None):
    version = plugin_version()
    out = out_dir or OUT_DIR
    os.makedirs(out, exist_ok=True)
    xml_path = build_xml.build(out_dir=out)
    with open(xml_path, "rb") as f:
        xml_bytes = f.read()
    validate_xml_bytes(xml_bytes, build_xml.XML_NAME)
    with open(os.path.join(ROOT, "LICENSE"), "rb") as f:
        license_bytes = f.read()

    mpackage_path = os.path.join(out, PACKAGE + ".mpackage")
    entries = {
        "config.lua": config_lua(version).encode("ascii"),
        build_xml.XML_NAME: xml_bytes,
        "LICENSE": license_bytes,
    }
    with zipfile.ZipFile(mpackage_path, "w") as zf:
        for arcname in sorted(entries):
            write_entry(zf, arcname, entries[arcname])
    inspect_zip(mpackage_path)
    with open(mpackage_path, "rb") as f:
        digest = sha256_bytes(f.read())
    return mpackage_path, xml_path, digest


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--check", action="store_true")
    parser.add_argument("--inspect")
    parser.add_argument("--out-dir", default=None)
    args = parser.parse_args()

    if args.inspect:
        if args.check:
            parser.error("--inspect and --check are mutually exclusive")
        inspect_zip(args.inspect)
        print("INSPECT OK: " + args.inspect)
        return
    if args.check:
        digests = []
        for _ in range(2):
            with tempfile.TemporaryDirectory() as tmp:
                _, _, d = build_zip(out_dir=tmp)
                digests.append(d)
        print("sha256 build 1: " + digests[0])
        print("sha256 build 2: " + digests[1])
        if digests[0] != digests[1]:
            raise SystemExit("ERROR: mpackage build is not deterministic")
        print("determinism OK: two builds identical")
        return

    mpackage_path, xml_path, digest = build_zip(out_dir=args.out_dir)
    with open(xml_path, "rb") as f:
        xml_digest = sha256_bytes(f.read())
    print(digest + "  " + mpackage_path)
    print(xml_digest + "  " + xml_path)


if __name__ == "__main__":
    main()
