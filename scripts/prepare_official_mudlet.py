#!/usr/bin/env python3
"""Extract official Mudlet 5.0.1 release archive after SHA-256 verification.

Supported archives:
  - Linux .tar containing Mudlet.AppImage -> --appimage-extract -> squashfs-root/mudlet
  - Windows NSIS installer .exe -> 7-Zip extraction -> real bin mudlet.exe
  - macOS .dmg -> hdiutil mount, Mudlet.app copy, detach -> Contents/MacOS/<CFBundleExecutable>

Prints the resolved mudlet binary path (with forward slashes) on stdout. Never connects
to any server and never contacts external URLs.
"""
from __future__ import annotations

import argparse
import hashlib
import os
import plistlib
import shutil
import subprocess
import sys
import tarfile
from pathlib import Path


def verify_sha256(archive_path, expected_hex: str) -> None:
    p = Path(archive_path)
    if not p.is_file():
        raise SystemExit("ERROR: archive not found: " + str(p))
    expected = (expected_hex or "").strip().lower()
    if len(expected) != 64 or any(c not in "0123456789abcdef" for c in expected):
        raise SystemExit("ERROR: invalid expected sha256")
    h = hashlib.sha256()
    with open(p, "rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    if h.hexdigest() != expected:
        raise SystemExit("ERROR: sha256 mismatch for " + str(p))


def _default_runner(cmd, **kwargs):
    kwargs.setdefault("check", False)
    if "capture_output" not in kwargs:
        kwargs["capture_output"] = True
    if "text" not in kwargs:
        kwargs["text"] = True
    proc = subprocess.run(cmd, **kwargs)
    rc = getattr(proc, "returncode", 0)
    if rc:
        out = getattr(proc, "stdout", "") or ""
        err = getattr(proc, "stderr", "") or ""
        sys.stderr.write(out + err)
        raise RuntimeError("command failed rc=%d: %s" % (rc, " ".join(str(c) for c in cmd[:4])))
    return proc


def _invoke(runner, cmd, **kwargs):
    if runner is None:
        return _default_runner(cmd, **kwargs)
    return runner(cmd, **kwargs)


def _find_7z(sevenzip=None):
    if sevenzip:
        return sevenzip
    found = shutil.which("7z") or shutil.which("7zz")
    if found:
        return found
    default = Path(r"C:\Program Files\7-Zip\7z.exe")
    if default.is_file():
        return str(default)
    raise SystemExit("ERROR: 7z executable not found")


def _extract_linux(archive_path: Path, dest: Path, runner) -> Path:
    dest.mkdir(parents=True, exist_ok=True)
    appimage_in_dest = dest / "Mudlet.AppImage"
    appimage_in_archive = archive_path.name.endswith(".AppImage") and archive_path.suffix == ".AppImage"
    if appimage_in_archive:
        shutil.copyfile(archive_path, appimage_in_dest)
    elif archive_path.name.endswith(".tar") or ".tar." in archive_path.name:
        with tarfile.open(archive_path, "r:*") as tf:
            try:
                tf.extractall(path=str(dest), filter="data")
            except TypeError:
                tf.extractall(path=str(dest))
    else:
        raise SystemExit("ERROR: unsupported Linux archive: " + str(archive_path))

    sq_mudlet = dest / "squashfs-root" / "mudlet"
    if not sq_mudlet.is_file():
        if not appimage_in_dest.is_file():
            raise SystemExit("ERROR: Mudlet.AppImage missing after tar extraction")
        os.chmod(appimage_in_dest, 0o755)
        _invoke(runner, [str(appimage_in_dest), "--appimage-extract"], cwd=str(dest))
    if not sq_mudlet.is_file():
        raise SystemExit("ERROR: squashfs-root/mudlet missing after appimage extract")
    os.chmod(sq_mudlet, 0o755)
    return sq_mudlet


def _extract_windows(archive_path: Path, dest: Path, runner, sevenzip=None) -> Path:
    dest.mkdir(parents=True, exist_ok=True)
    exe7z = _find_7z(sevenzip)
    try:
        _invoke(runner, [exe7z, "x", str(archive_path), "-o" + str(dest), "-y", "-bso0", "-bse0"])
    except RuntimeError:
        _invoke(runner, [exe7z, "x", str(archive_path), "-o" + str(dest), "-y", "-tnsis", "-bso0", "-bse0"])
    candidates = []
    for p in dest.rglob("mudlet.exe"):
        parts = set(p.parts)
        if "$PLUGINSDIR" in parts or "$TEMP" in parts:
            continue
        if "uninstall" in p.name.lower():
            continue
        candidates.append(p)
    if not candidates:
        raise SystemExit("ERROR: mudlet.exe not found after NSIS extraction")
    best = max(candidates, key=lambda p: p.stat().st_size)
    return best


def _extract_macos(archive_path: Path, dest: Path, runner) -> Path:
    dest.mkdir(parents=True, exist_ok=True)
    mount = dest / "dmg-mount"
    mount.mkdir(parents=True, exist_ok=True)
    attached = False
    try:
        _invoke(runner, ["hdiutil", "attach", "-nobrowse", "-readonly", "-mountpoint", str(mount), str(archive_path)])
        attached = True
        app_dirs = sorted(mount.glob("Mudlet.app")) or sorted(mount.glob("*.app"))
        if not app_dirs:
            raise SystemExit("ERROR: Mudlet.app not found inside DMG")
        app_src = app_dirs[0]
        app_dst = dest / app_src.name
        if app_dst.exists():
            shutil.rmtree(app_dst)
        shutil.copytree(app_src, app_dst, symlinks=True, copy_function=shutil.copyfile)
        plist_path = app_dst / "Contents" / "Info.plist"
        exe_name = "mudlet"
        if plist_path.is_file():
            info = plistlib.loads(plist_path.read_bytes())
            exe_name = info.get("CFBundleExecutable") or exe_name
        for folder_name in ("MacOS", "Frameworks", "PlugIns", "plugins"):
            folder = app_dst / "Contents" / folder_name
            if folder.is_dir():
                for p in folder.rglob("*"):
                    if p.is_file() and not p.is_symlink():
                        mode = p.stat().st_mode
                        os.chmod(p, mode | 0o100)
        binary = app_dst / "Contents" / "MacOS" / exe_name
        if not binary.is_file():
            raise SystemExit("ERROR: macOS bundle executable missing: " + str(binary))
        os.chmod(binary, 0o755)
        return binary
    finally:
        if attached:
            try:
                if runner is None:
                    subprocess.run(["hdiutil", "detach", str(mount)], capture_output=True, text=True, timeout=60)
                else:
                    runner(["hdiutil", "detach", str(mount)])
            except Exception:
                pass


def extract_mudlet_archive(archive_path, dest_dir, platform_name=None, runner=None, sevenzip=None) -> str:
    plat = platform_name or sys.platform
    archive_path = Path(archive_path).resolve()
    dest = Path(dest_dir).resolve()
    if plat.startswith("linux"):
        binary = _extract_linux(archive_path, dest, runner)
    elif plat.startswith("win"):
        binary = _extract_windows(archive_path, dest, runner, sevenzip=sevenzip)
    elif plat.startswith("darwin") or plat == "macos":
        binary = _extract_macos(archive_path, dest, runner)
    else:
        raise SystemExit("ERROR: unsupported platform: " + plat)
    if not binary.is_file():
        raise SystemExit("ERROR: mudlet binary missing: " + str(binary))
    return str(binary)


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--archive", required=True)
    ap.add_argument("--sha256", required=True)
    ap.add_argument("--dest", required=True)
    args = ap.parse_args()
    verify_sha256(args.archive, args.sha256)
    binary = extract_mudlet_archive(args.archive, args.dest)
    print(Path(binary).as_posix())
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
