import hashlib
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
import install_offscreen_platform as off  # noqa: E402


class OffscreenPluginInstallerTests(unittest.TestCase):
    def test_constants_pinned_and_size_matches(self):
        self.assertEqual(len(off.OFFSCREEN_SHA256), 64)
        self.assertEqual(off.OFFSCREEN_SIZE, 31040190)
        self.assertEqual(off.OFFSCREEN_SHA256, "fb9e4a68f2d217dcea330208a79b087b3f729cc7118ff2ca40be193cf80c7606")
        self.assertIn("6.11.3", off.OFFSCREEN_URL)
        self.assertIn("qtbase-MacOS", off.OFFSCREEN_URL)

    def test_install_extracts_plugin_copies_to_qcocoa_dir_and_signs(self):
        payload = b"fake-offscreen-dylib-bytes"
        sha = hashlib.sha256(payload).hexdigest()
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            archive = root / "qtbase.7z"
            archive.write_bytes(payload)
            app = root / "Mudlet.app"
            plat = app / "Contents" / "PlugIns" / "platforms"
            plat.mkdir(parents=True)
            (plat / "libqcocoa.dylib").write_bytes(b"cocoa")
            macos_dir = app / "Contents" / "MacOS"
            macos_dir.mkdir()
            mudlet_bin = macos_dir / "mudlet"
            mudlet_bin.write_bytes(b"macho")

            calls = []

            def fake_runner(cmd, **kwargs):
                calls.append(list(cmd))
                if "7z" in cmd[0] or cmd[0].endswith("7z"):
                    out_arg = next(a for a in cmd if a.startswith("-o"))
                    out_dir = Path(out_arg[2:])
                    out_dir.mkdir(parents=True, exist_ok=True)
                    (out_dir / "libqoffscreen.dylib").write_bytes(b"offscreen-binary")
                return None

            orig_size = off.OFFSCREEN_SIZE
            orig_sha = off.OFFSCREEN_SHA256
            try:
                off.OFFSCREEN_SIZE = len(payload)
                off.OFFSCREEN_SHA256 = sha
                dest = off.install_offscreen_plugin(
                    str(mudlet_bin), str(archive), runner=fake_runner, sevenzip="/fake/7z"
                )
            finally:
                off.OFFSCREEN_SIZE = orig_size
                off.OFFSCREEN_SHA256 = orig_sha

            self.assertEqual(Path(dest), plat / "libqoffscreen.dylib")
            self.assertEqual(Path(dest).read_bytes(), b"offscreen-binary")
            codesign_targets = [c[-1] for c in calls if c[0] == "codesign"]
            self.assertIn(str(dest), codesign_targets)
            self.assertIn(str(app), codesign_targets)

    def test_rejects_bad_sha256_before_extraction(self):
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp, "bad.7z")
            p.write_bytes(b"bad")
            with self.assertRaises(SystemExit):
                off.install_offscreen_plugin(str(p), str(p))


if __name__ == "__main__":
    unittest.main()
