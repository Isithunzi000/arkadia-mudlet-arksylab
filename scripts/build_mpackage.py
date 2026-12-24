#!/usr/bin/env python3
"""Deterministic .mpackage build with bundled native KDF helpers (KONWENCJE section 2).

Fixed asset names without version: arkadia_mudlet_arksylab.mpackage and .xml.
Package contains exactly: config.lua, XML, LICENSE plus native/{linux,windows,macos}
manifest.lua and hashed binary named in manifest. Sorted entries, fixed 1980-01-01 date,
fixed POSIX mode, ZIP_DEFLATED, no 'created' field. --check proves identical builds.
"""
import argparse
import hashlib
import json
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
    "ArkSylab - sylabowy kamufla\u017c mowy do gry Arkadia MUD (arkadia.rpg.pl) dla klienta Mudlet. "
    "ArkSylab - syllabic speech steganography for Arkadia MUD (arkadia.rpg.pl), Mudlet client."
)
FIXED_DATE = (1980, 1, 1, 0, 0, 0)
NATIVE_PLATFORMS = ("linux", "macos", "windows")
EXT_BY_PLATFORM = {"linux": ".so", "macos": ".dylib", "windows": ".dll"}
LIB_NAME_RE = {
    p: re.compile(r"^arksylab_kdf_[0-9a-f]{12}" + re.escape(EXT_BY_PLATFORM[p]) + "$")
    for p in NATIVE_PLATFORMS
}
DEFAULT_NATIVE_DIR = os.path.join(ROOT, "build", "native")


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


def parse_manifest(text):
    if not isinstance(text, str):
        raise SystemExit("ERROR: native manifest must be text")
    mf = re.search(r'\["file"\]="([^"]+)"', text)
    ms = re.search(r'\["sha256"\]="([0-9a-fA-F]{64})"', text)
    mz = re.search(r'\["size"\]=(\d+)', text)
    if not mf or not ms or not mz:
        raise SystemExit("ERROR: native manifest fields incomplete")
    return mf.group(1), ms.group(1).lower(), int(mz.group(1))


def native_entries_from_dir(native_dir):
    out = {}
    for plat in NATIVE_PLATFORMS:
        pdir = os.path.join(native_dir, plat)
        mpath = os.path.join(pdir, "manifest.lua")
        if not os.path.isfile(mpath):
            raise SystemExit("ERROR: missing native manifest for " + plat + " at " + mpath)
        with open(mpath, "rb") as f:
            mraw = f.read()
        try:
            mtext = mraw.decode("ascii")
        except UnicodeDecodeError:
            raise SystemExit("ERROR: native manifest not ascii for " + plat)
        fname, sha, size = parse_manifest(mtext)
        if not LIB_NAME_RE[plat].match(fname):
            raise SystemExit("ERROR: invalid native binary filename for " + plat + ": " + fname)
        lib_path = os.path.join(pdir, fname)
        if not os.path.isfile(lib_path):
            raise SystemExit("ERROR: missing native binary for " + plat + ": " + lib_path)
        with open(lib_path, "rb") as f:
            ldata = f.read()
        if len(ldata) != size or sha256_bytes(ldata) != sha:
            raise SystemExit("ERROR: native binary hash/size mismatch for " + plat)
        out[f"native/{plat}/manifest.lua"] = mraw
        out[f"native/{plat}/{fname}"] = ldata
    return out


def inspect_zip(path):
    with zipfile.ZipFile(path) as zf:
        names = sorted(zf.namelist())
        if len(names) != 9 or len(set(names)) != 9:
            raise SystemExit("ERROR: expected exactly 9 zip entries, got " + repr(names))
        base = ["config.lua", build_xml.XML_NAME, "LICENSE"]
        for b in base:
            if b not in names:
                raise SystemExit("ERROR: missing base entry in zip: " + b)
        if zf.testzip() is not None:
            raise SystemExit("ERROR: zip CRC check failed")
        cfg = zf.read("config.lua").decode("utf-8")
        if re.search(r"^created\s*=", cfg, re.MULTILINE):
            raise SystemExit("ERROR: config.lua contains created field")
        if ('mpackage = "' + PACKAGE + '"') not in cfg:
            raise SystemExit("ERROR: config.lua mpackage mismatch")
        seen_arcs = set()
        for plat in NATIVE_PLATFORMS:
            mname = f"native/{plat}/manifest.lua"
            if mname not in names:
                raise SystemExit("ERROR: missing native manifest in zip: " + mname)
            mtext = zf.read(mname).decode("ascii")
            fname, sha, size = parse_manifest(mtext)
            if not LIB_NAME_RE[plat].match(fname):
                raise SystemExit("ERROR: invalid manifest filename in zip for " + plat)
            arc = f"native/{plat}/{fname}"
            if arc not in names:
                raise SystemExit("ERROR: binary named in manifest missing from zip: " + arc)
            seen_arcs.add(mname)
            seen_arcs.add(arc)
            ldata = zf.read(arc)
            if len(ldata) != size or sha256_bytes(ldata) != sha:
                raise SystemExit("ERROR: native binary inside zip fails sha256/size check for " + plat)
        allowed = set(base) | seen_arcs
        if set(names) != allowed:
            raise SystemExit("ERROR: unexpected zip entries: " + repr(sorted(set(names) - allowed)))
    return True


def build_zip(out_dir=None, native_dir=None):
    version = plugin_version()
    out = out_dir or OUT_DIR
    os.makedirs(out, exist_ok=True)
    xml_path = build_xml.build(out_dir=out)
    with open(xml_path, "rb") as f:
        xml_bytes = f.read()
    validate_xml_bytes(xml_bytes, build_xml.XML_NAME)
    with open(os.path.join(ROOT, "LICENSE"), "rb") as f:
        license_bytes = f.read()

    entries = {
        "config.lua": config_lua(version).encode("utf-8"),
        build_xml.XML_NAME: xml_bytes,
        "LICENSE": license_bytes,
    }
    entries.update(native_entries_from_dir(native_dir or DEFAULT_NATIVE_DIR))
    mpackage_path = os.path.join(out, PACKAGE + ".mpackage")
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
    parser.add_argument("--native-dir", default=None)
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
                _, _, d = build_zip(out_dir=tmp, native_dir=args.native_dir)
                digests.append(d)
        print("sha256 build 1: " + digests[0])
        print("sha256 build 2: " + digests[1])
        if digests[0] != digests[1]:
            raise SystemExit("ERROR: mpackage build is not deterministic")
        print("determinism OK: two builds identical")
        return

    mpackage_path, xml_path, digest = build_zip(out_dir=args.out_dir, native_dir=args.native_dir)
    with open(xml_path, "rb") as f:
        xml_digest = sha256_bytes(f.read())
    print(digest + "  " + mpackage_path)
    print(xml_digest + "  " + xml_path)


if __name__ == "__main__":
    main()
