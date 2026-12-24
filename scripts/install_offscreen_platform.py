#!/usr/bin/env python3
"""Install official Qt 6.11.3 offscreen QPA plugin into a local copy of Mudlet.app.

Uses the official Qt online repository qtbase archive (universal x86_64+arm64) with
pinned byte size and SHA-256. The offscreen platform never converts cursor pixmaps to
CGImage, avoiding a Qt 6.11.3 cocoa cursor conversion crash on headless CI runners.
Used ONLY by CI bundle probes; never shipped inside the plugin package.
"""
from __future__ import annotations

import argparse
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from prepare_official_mudlet import verify_sha256  # noqa: E402

OFFSCREEN_URL = (
    "https://download.qt.io/online/qtsdkrepository/mac_x64/desktop/qt6_6113/qt6_6113/"
    "qt.qt6.6113.clang_64/6.11.3-0-202610220312"
    "qtbase-MacOS-MacOS_15-Clang-MacOS-MacOS_15-X86_64-ARM64.7z"
)
OFFSCREEN_SHA256 = "fb9e4a68f2d217dcea330208a79b087b3f729cc7118ff2ca40be193cf80c7606"
OFFSCREEN_SIZE = 31040190
MEMBER_PATH = "plugins/platforms/libqoffscreen.dylib"


def _find_7z(sevenzip=None):
    if sevenzip:
        return sevenzip
    for name in ("7z", "7zz", "7za"):
        found = shutil.which(name)
        if found:
            return found
    return None


def _invoke(runner, cmd):
    if runner is not None:
        return runner(cmd)
    proc = subprocess.run(cmd, capture_output=True, text=True, timeout=120)
    if proc.returncode != 0:
        sys.stderr.write((proc.stdout or "") + (proc.stderr or ""))
        raise SystemExit("command failed rc=%d: %s" % (proc.returncode, " ".join(cmd[:4])))
    return proc


def install_offscreen_plugin(mudlet_bin, archive_path, runner=None, sevenzip=None) -> str:
    archive_path = Path(archive_path).resolve()
    verify_sha256(archive_path, OFFSCREEN_SHA256)
    if archive_path.stat().st_size != OFFSCREEN_SIZE:
        raise SystemExit("ERROR: qtbase archive size mismatch: %d" % archive_path.stat().st_size)

    mudlet_bin = Path(mudlet_bin).resolve()
    app_bundle = None
    for parent in mudlet_bin.parents:
        if parent.suffix == ".app":
            app_bundle = parent
            break
    if app_bundle is None:
        raise SystemExit("ERROR: Mudlet.app bundle not found for " + str(mudlet_bin))

    cocoa_libs = sorted(app_bundle.rglob("libqcocoa.dylib"))
    if cocoa_libs:
        platforms_dir = cocoa_libs[0].parent
    else:
        platforms_dir = app_bundle / "Contents" / "PlugIns" / "platforms"
        platforms_dir.mkdir(parents=True, exist_ok=True)
    dest = platforms_dir / "libqoffscreen.dylib"

    exe7z = _find_7z(sevenzip)
    with tempfile.TemporaryDirectory(prefix="offscreen-qpa-") as tmp:
        tmp_dir = Path(tmp)
        if exe7z:
            _invoke(runner, [exe7z, "e", str(archive_path), "-o" + str(tmp_dir), MEMBER_PATH, "-y", "-bso0", "-bse0"])
            extracted = tmp_dir / "libqoffscreen.dylib"
        else:
            _invoke(runner, ["/usr/bin/tar", "-xf", str(archive_path), "-C", str(tmp_dir), MEMBER_PATH])
            extracted = tmp_dir / MEMBER_PATH
        if not extracted.is_file():
            raise SystemExit("ERROR: libqoffscreen.dylib missing after extraction")
        shutil.copyfile(extracted, dest)

    os.chmod(dest, 0o755)
    _invoke(runner, ["codesign", "--force", "--sign", "-", str(dest)])
    _invoke(runner, ["codesign", "--force", "--deep", "--sign", "-", str(app_bundle)])
    print("Installed offscreen platform plugin: " + str(dest))
    return str(dest)


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--mudlet", required=True)
    ap.add_argument("--archive", required=True)
    args = ap.parse_args()
    install_offscreen_plugin(args.mudlet, args.archive)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
