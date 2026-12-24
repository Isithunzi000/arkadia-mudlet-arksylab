import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tests" / "native"))

import native_bundle_probe as probe  # noqa: E402


class AppleProbeShimTests(unittest.TestCase):
    def test_resign_and_env_sets_dyld_insert_for_bundle(self):
        with tempfile.TemporaryDirectory() as tmp:
            app = Path(tmp, "Mudlet.app")
            macos = app / "Contents" / "MacOS"
            macos.mkdir(parents=True)
            bin_path = macos / "mudlet"
            bin_path.write_bytes(b"macho")
            shim = Path(tmp, "shim.dylib")
            shim.write_bytes(b"shim")
            calls = []

            def fake_run(cmd, **kwargs):
                calls.append(cmd)
                class R:
                    returncode = 0
                    stdout = "ok"
                    stderr = ""
                return R()

            with mock.patch.object(probe.subprocess, "run", side_effect=fake_run):
                env_out = {}
                probe.prepare_apple_bundle_shim(str(bin_path), str(shim), env_out)

            self.assertTrue(any(c[0] == "codesign" for c in calls), calls)
            sign_cmd = next(c for c in calls if c[0] == "codesign")
            self.assertIn("--deep", sign_cmd)
            self.assertIn("--sign", sign_cmd)
            self.assertTrue(str(app) in sign_cmd)
            self.assertEqual(env_out.get("DYLD_INSERT_LIBRARIES"), str(shim))
            self.assertEqual(env_out.get("DYLD_FORCE_FLAT_NAMESPACE"), "1")

    def test_shim_c_source_exists_and_is_ascii(self):
        c_file = ROOT / "tests" / "native" / "apple_cursor_colorspace_shim.c"
        self.assertTrue(c_file.is_file())
        raw = c_file.read_bytes()
        raw.decode("ascii")
        self.assertNotIn(b"DYLD_INTERPOSE(", raw)
        self.assertIn(b"CGColorSpaceCreateWithName", raw)
        self.assertIn(b"CGColorSpaceCreateWithICCData(", raw)


if __name__ == "__main__":
    unittest.main()
