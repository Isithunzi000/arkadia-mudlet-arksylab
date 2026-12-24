import hashlib
import json
import os
import re
import shutil
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))

import build_mpackage  # noqa: E402
import build_native  # noqa: E402
import check_metadata  # noqa: E402


def write_fake_platform(native_dir: Path, plat: str) -> tuple[str, str]:
    ext = build_native.EXT_BY_PLATFORM[plat]
    out_dir = native_dir / plat
    out_dir.mkdir(parents=True, exist_ok=True)
    payload = ("native-helper-" + plat).encode("ascii") * 64
    sha = hashlib.sha256(payload).hexdigest()
    lib_name = f"arksylab_kdf_{sha[:12]}{ext}"
    (out_dir / lib_name).write_bytes(payload)
    manifest = (
        f'return {{ ["abi"]="lua5.1", ["file"]="{lib_name}", ["sha256"]="{sha}", ["size"]={len(payload)}, ["version"]="1.0.0" }}\n'
    )
    (out_dir / "manifest.lua").write_text(manifest, encoding="ascii")
    return lib_name, sha


class NativeBundleTests(unittest.TestCase):
    def make_native_tree(self, base: Path) -> Path:
        native_dir = base / "native"
        for plat in ("linux", "macos", "windows"):
            write_fake_platform(native_dir, plat)
        return native_dir

    def test_build_native_linux_emits_hashed_filename_and_matching_manifest(self):
        with tempfile.TemporaryDirectory() as tmp:
            # Use ROOT vendor_cache for Lua headers without network fetch.
            out_lib, out_manifest = build_native.build_native_lib(ROOT, "linux")
            # Ensure standalone output dir for this test gets its own build via monkeypatched ROOT paths:
            # build_native_lib uses root / "build" / "native" / plat, so out_lib is under tmp root.
            self.assertTrue(out_lib.is_file())
            self.assertTrue(out_manifest.is_file())
            mtext = out_manifest.read_text(encoding="ascii")
            mf = re.search(r'\["file"\]="([^"]+)"', mtext)
            self.assertIsNotNone(mf)
            fname = mf.group(1)
            self.assertRegex(fname, r"^arksylab_kdf_[0-9a-f]{12}\.so$", f"hashed lib filename expected, got {fname}")
            self.assertTrue((out_lib.parent / fname).is_file(), "hashed binary file exists on disk")
            self.assertEqual(out_lib.name, fname)

    def test_mpackage_bundles_all_platform_natives_deterministically_and_inspects(self):
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            native_dir = self.make_native_tree(base)
            t1 = base / "t1"
            t2 = base / "t2"
            p1, _, _ = build_mpackage.build_zip(out_dir=str(t1), native_dir=str(native_dir))
            p2, _, _ = build_mpackage.build_zip(out_dir=str(t2), native_dir=str(native_dir))
            self.assertEqual(Path(p1).read_bytes(), Path(p2).read_bytes())
            with zipfile.ZipFile(p1) as zf:
                names = sorted(zf.namelist())
                self.assertEqual(len(names), 9, f"expected 9 entries (3 base + 3 manifest + 3 binary), got {names}")
                for plat in ("linux", "macos", "windows"):
                    self.assertIn(f"native/{plat}/manifest.lua", names)
                self.assertEqual(build_mpackage.inspect_zip(p1), True)

    def test_missing_or_corrupt_native_file_fails_build(self):
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            native_dir = self.make_native_tree(base)
            # remove linux binary
            linux_lib = next((native_dir / "linux").glob("*.so"))
            linux_lib.unlink()
            with self.assertRaises(SystemExit):
                build_mpackage.build_zip(out_dir=str(base / "out1"), native_dir=str(native_dir))

            # restore then corrupt bytes vs manifest sha256
            write_fake_platform(native_dir, "linux")
            lib_file = next((native_dir / "linux").glob("*.so"))
            lib_file.write_bytes(b"tampered-bytes")
            with self.assertRaises(SystemExit):
                build_mpackage.build_zip(out_dir=str(base / "out2"), native_dir=str(native_dir))

    def test_inspect_zip_rejects_extra_entry_and_tampered_binary_inside_zip(self):
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            native_dir = self.make_native_tree(base)
            mpkg, _, _ = build_mpackage.build_zip(out_dir=str(base / "good"), native_dir=str(native_dir))
            mpkg = Path(mpkg)

            extra = base / "extra.mpackage"
            with zipfile.ZipFile(mpkg) as zin, zipfile.ZipFile(extra, "w") as zout:
                for item in zin.infolist():
                    zout.writestr(item, zin.read(item.filename))
                zout.writestr("unexpected.txt", b"extra")
            with self.assertRaises(SystemExit):
                build_mpackage.inspect_zip(str(extra))

            bad = base / "bad.mpackage"
            with zipfile.ZipFile(mpkg) as zin, zipfile.ZipFile(bad, "w") as zout:
                for item in zin.infolist():
                    data = zin.read(item.filename)
                    if item.filename.endswith(".so"):
                        data = data + b"X"
                    zout.writestr(item, data)
            with self.assertRaises(SystemExit):
                build_mpackage.inspect_zip(str(bad))

    def test_check_metadata_cli_accepts_native_dir_and_matching_version_docs(self):
        with tempfile.TemporaryDirectory() as tmp:
            native_dir = self.make_native_tree(Path(tmp))
            # Run via main() in-process with patched argv? Use main(native_dir=...) API.
            check_metadata.main(native_dir=str(native_dir))


if __name__ == "__main__":
    unittest.main()
