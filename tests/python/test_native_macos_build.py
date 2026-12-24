import shutil
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
import build_native  # noqa: E402


class MacosUniversalBuildTests(unittest.TestCase):
    def test_macos_build_uses_min_version_lipo_and_codesigns_before_hashing(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "native").mkdir()
            (root / "native" / "arksylab_kdf.c").write_text("/* stub */", encoding="ascii")
            lua_inc = root / "lua-inc"
            lua_inc.mkdir()
            calls = []

            class Res:
                def __init__(self, out=""):
                    self.stdout = out
                    self.returncode = 0

            def fake_run(cmd):
                calls.append(list(cmd))
                if "-o" in cmd and "--arch" not in cmd:
                    pass
                if "lipo" in cmd and "-create" in cmd:
                    out_path = Path(cmd[cmd.index("-output") + 1])
                    out_path.write_bytes(b"lipo-binary-content")
                    return Res("")
                if "lipo" in cmd and "-archs" in cmd:
                    return Res("x86_64 arm64")
                if "-o" in cmd:
                    out_path = Path(cmd[cmd.index("-o") + 1])
                    out_path.write_bytes(b"slice-" + cmd[cmd.index("-arch") + 1].encode())
                if cmd[0] == "codesign":
                    out_path = Path(cmd[-1])
                    out_path.write_bytes(out_path.read_bytes() + b"+adhoc-signature")
                return Res("")

            with mock.patch.object(build_native, "ensure_lua_source", return_value=lua_inc), \
                 mock.patch.object(build_native, "pick_compiler", return_value="clang"), \
                 mock.patch.object(build_native, "run_cmd", side_effect=fake_run):
                lib_path, manifest_path = build_native.build_native_lib(root=root, plat="macos")

            self.assertTrue(lib_path.name.startswith("arksylab_kdf_") and lib_path.name.endswith(".dylib"))
            self.assertEqual(lib_path.read_bytes(), b"lipo-binary-content+adhoc-signature")
            codesign_idx = next(i for i, c in enumerate(calls) if c[0] == "codesign")
            self.assertEqual(calls[codesign_idx][:4], ["codesign", "--force", "--sign", "-"])
            arch_flags = [c[c.index("-arch") + 1] for c in calls if "-arch" in c]
            self.assertEqual(sorted(arch_flags), ["arm64", "x86_64"])
            compile_cmds = [c for c in calls if "-arch" in c]
            for c in compile_cmds:
                self.assertIn("-mmacosx-version-min=11.0", c)


if __name__ == "__main__":
    unittest.main()
