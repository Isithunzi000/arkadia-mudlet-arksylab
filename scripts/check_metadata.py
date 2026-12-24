#!/usr/bin/env python3
"""Metadata consistency guard: version.lua == XML == config.lua, README and RELEASES sections."""
import os
import re
import sys
import tempfile
import zipfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import build_mpackage

ROOT = build_mpackage.ROOT
REQUIRED_README_SECTIONS = [
    "## Instalacja", "## Wysy\u0142ka i odbi\u00f3r", "## Komendy `/arksylab`",
    "## Ostrze\u017cenia", "## Licencja",
]


def fail(msg):
    raise SystemExit("ERROR metadata: " + msg)


def extract_release_notes(text, version):
    lines = text.splitlines()
    target = "## v" + version
    out = []
    found = False
    for line in lines:
        if line.strip() == target:
            found = True
            continue
        if found and line.startswith("## "):
            break
        if found:
            out.append(line)
    return "\n".join(out).strip()


def main(native_dir=None):
    with open(os.path.join(ROOT, "src", "arksylab", "version.lua"), encoding="ascii") as f:
        m = re.search(r'local ARKSYLAB_VERSION = "([^"]+)"', f.read())
    if not m:
        fail("ARKSYLAB_VERSION missing in version.lua")
    version = m.group(1)
    if not re.fullmatch(r"\d+\.\d+\.\d+", version):
        fail("version %r is not X.Y.Z" % version)

    with tempfile.TemporaryDirectory() as tmp:
        mpkg, xml_path, _ = build_mpackage.build_zip(out_dir=tmp, native_dir=native_dir)
        with open(xml_path, encoding="utf-8") as f:
            xml = f.read()
        mv = re.search(r'local PLUGIN_VERSION = "([^"]+)"', xml)
        if not mv or mv.group(1) != version:
            fail("XML PLUGIN_VERSION mismatch with version.lua")
        mb = re.search(r'local PLUGIN_BUILD\s+= "([^"]+)"', xml)
        if not mb or not re.fullmatch(r"\d{2}-\d{2}-\d{4}", mb.group(1)):
            fail("XML PLUGIN_BUILD stamp invalid")
        with zipfile.ZipFile(mpkg) as zf:
            try:
                build_mpackage.inspect_zip(mpkg)
            except SystemExit as exc:
                fail("mpackage inspect failed: %s" % exc)
            cfg = zf.read("config.lua").decode("utf-8")
        if not re.search(r'^version = "%s"$' % re.escape(version), cfg, re.MULTILINE):
            fail("config.lua version mismatch")
        if re.search(r"^created\s*=", cfg, re.MULTILINE):
            fail("config.lua must not contain created")
        if 'mpackage = "arkadia_mudlet_arksylab"' not in cfg:
            fail("config.lua mpackage name wrong")
        if 'author = "Isithunzi000"' not in cfg:
            fail("config.lua author wrong")
        expected_desc = (
            "ArkSylab - sylabowy kamufla\u017c mowy do gry Arkadia MUD (arkadia.rpg.pl) dla klienta Mudlet. "
            "ArkSylab - syllabic speech steganography for Arkadia MUD (arkadia.rpg.pl), Mudlet client."
        )
        if 'description = "' + expected_desc + '"\n' not in cfg:
            fail("config.lua description does not match the agreed ArkSylab text")
        if "arkadia" not in expected_desc.lower():
            fail("config.lua description must contain arkadia keyword")

    with open(os.path.join(ROOT, "README.md"), encoding="utf-8") as f:
        readme = f.read()
    for section in REQUIRED_README_SECTIONS:
        if section not in readme:
            fail("README missing section: " + section)
    if "arkadia.rpg.pl" not in readme or "/arksylab" not in readme:
        fail("README missing Arkadia domain or /arksylab command")

    with open(os.path.join(ROOT, "docs", "RELEASES.md"), encoding="utf-8") as f:
        rel_text = f.read()
    if not extract_release_notes(rel_text, version):
        fail("docs/RELEASES.md has no non-empty section ## v" + version)

    print("METADATA OK: version %s consistent and README/RELEASES complete" % version)


if __name__ == "__main__":
    import argparse
    ap = argparse.ArgumentParser()
    ap.add_argument("--native-dir", default=None)
    args = ap.parse_args()
    main(native_dir=args.native_dir)
