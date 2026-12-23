import io
import json
import os
import shutil
import subprocess
import sys
import tarfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))

import fetch_library  # noqa: E402

EXPECTED_COMMIT = "6b4116b8b8728d6f5c7ddc34948844f6403f209f"
EXPECTED_TARBALL_SHA = "6f84162b4450acbe5075364aa5166d54a0b3180ce3f7787faa2f0d0015f8e42a"
LUA_TARBALL_SHA = "2640fc56a795f29d28ef15e13c34a47e223960b0240e8cb0a82d9b0738695333"


def make_tarball(version="1.2.0", traversal=False):
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode="w:gz") as tf:
        root_name = "arksylab-js-%s" % version

        def add(name, data):
            info = tarfile.TarInfo(name)
            info.size = len(data)
            tf.addfile(info, io.BytesIO(data))

        add(root_name + "/package.json", json.dumps({"version": version}).encode())
        add(
            root_name + "/packages/arksylab-js/src/syllables.js",
            b"export const ok = 1;\n",
        )
        if traversal:
            add("../evil.lua", b"return true\n")
    return buf.getvalue()


class LibraryPinTests(unittest.TestCase):
    def test_pin_file_has_expected_values(self):
        pin = fetch_library.load_pin(str(ROOT))
        self.assertEqual(pin.get("repository"), "Isithunzi000/arksylab-js")
        self.assertEqual(pin.get("tag"), "v1.2.0")
        self.assertEqual(pin.get("commitSha"), EXPECTED_COMMIT)
        self.assertEqual(pin.get("tarballSha256"), EXPECTED_TARBALL_SHA)
        self.assertEqual(len(pin.get("tagObjectSha") or ""), 40)
        self.assertTrue((pin.get("tarballUrl") or "").startswith("https://codeload.github.com/Isithunzi000/arksylab-js/"))

    def test_cached_library_is_valid_and_idempotent(self):
        import hashlib
        import tempfile
        with tempfile.TemporaryDirectory() as tmp:
            raw = make_tarball(version="1.2.0")
            pin = fetch_library.load_pin(str(ROOT))
            pin["tarballSha256"] = hashlib.sha256(raw).hexdigest()
            (Path(tmp) / "LIBRARY-PIN.json").write_text(json.dumps(pin), encoding="utf-8")
            path = Path(fetch_library.load_library(tmp, downloader=lambda url: raw))
            self.assertTrue(path.is_dir(), str(path))
            marker = path / ".verified.json"
            self.assertTrue(marker.is_file())
            marker_data = json.loads(marker.read_text(encoding="utf-8"))
            self.assertEqual(marker_data.get("commitSha"), EXPECTED_COMMIT)
            self.assertTrue((path / "packages/arksylab-js/src/syllables.js").is_file())

            def forbidden_downloader(url):
                raise AssertionError("network called on verified cache hit: " + url)

            path2 = fetch_library.load_library(tmp, downloader=forbidden_downloader)
            self.assertEqual(Path(path2), path)

    def test_repo_vendor_cache_present_when_fetched(self):
        path = Path(fetch_library.load_library(str(ROOT)))
        self.assertTrue((path / "packages/arksylab-js/src/syllables.js").is_file(), str(path))

    def test_bad_sha256_rejected_and_no_partial_cache_left(self):
        import tempfile
        with tempfile.TemporaryDirectory() as tmp:
            shutil.copyfile(ROOT / "LIBRARY-PIN.json", Path(tmp) / "LIBRARY-PIN.json")
            with self.assertRaises(ValueError):
                fetch_library.load_library(tmp, downloader=lambda url: b"bad bytes")
            self.assertFalse((Path(tmp) / "vendor_cache" / "arksylab-js").exists())

    def test_synthetic_good_tarball_extract_and_version_and_traversal_checks(self):
        import tempfile
        with tempfile.TemporaryDirectory() as tmp:
            raw = make_tarball(version="1.2.0")
            import hashlib
            digest = hashlib.sha256(raw).hexdigest()
            pin = {
                "tag": "v1.2.0",
                "tarballUrl": "https://codeload.github.com/Isithunzi000/arksylab-js/tar.gz/refs/tags/v1.2.0",
                "tarballSha256": digest,
                "commitSha": EXPECTED_COMMIT,
            }
            (Path(tmp) / "LIBRARY-PIN.json").write_text(json.dumps(pin), encoding="utf-8")
            path = Path(fetch_library.load_library(tmp, downloader=lambda url: raw))
            self.assertTrue((path / "packages/arksylab-js/src/syllables.js").is_file())

            # Version mismatch inside otherwise valid archive is rejected.
            bad_raw = make_tarball(version="9.9.9")
            pin["tarballSha256"] = hashlib.sha256(bad_raw).hexdigest()
            (Path(tmp) / "LIBRARY-PIN.json").write_text(json.dumps(pin), encoding="utf-8")
            with self.assertRaises(ValueError):
                fetch_library.load_library(tmp, downloader=lambda url: bad_raw)

            # Path traversal member is rejected and never written outside target.
            trav_raw = make_tarball(traversal=True)
            pin["tarballSha256"] = hashlib.sha256(trav_raw).hexdigest()
            (Path(tmp) / "LIBRARY-PIN.json").write_text(json.dumps(pin), encoding="utf-8")
            with self.assertRaises((tarfile.TarError, ValueError, OSError)):
                fetch_library.load_library(tmp, downloader=lambda url: trav_raw)
            self.assertFalse((Path(tmp) / "evil.lua").exists())

    def test_workflow_builds_pinned_lua_and_runs_lua_suite_and_pin_checks(self):
        yml = (ROOT / ".github" / "workflows" / "tests.yml").read_text(encoding="utf-8")
        self.assertIn("lua-5.1.5.tar.gz", yml)
        self.assertIn(LUA_TARBALL_SHA, yml)
        self.assertIn("python3 scripts/fetch_library.py", yml)
        self.assertIn("node scripts/gen_from_pin.mjs --check", yml)
        self.assertIn("tests/lua/run.lua", yml)
        self.assertIn("LUA_BIN", yml)


class GenDataParityTests(unittest.TestCase):
    def test_generated_lua_matches_pinned_js_canonical(self):
        node_bin = os.environ.get("NODE_BIN") or shutil.which("node")
        self.assertIsNotNone(node_bin, "node binary required on PATH or NODE_BIN")

        check = subprocess.run(
            [node_bin, "scripts/gen_from_pin.mjs", "--check"],
            cwd=str(ROOT), capture_output=True, text=True,
        )
        self.assertEqual(check.returncode, 0, check.stdout + check.stderr)

        expected_js = subprocess.run(
            [
                node_bin, "--input-type=module", "-e",
                "import { buildModel, canonicalModel } from './scripts/gen_from_pin.mjs';"
                "const m = await buildModel('vendor_cache/arksylab-js');"
                "process.stdout.write(JSON.stringify(canonicalModel(m)));",
            ],
            cwd=str(ROOT), capture_output=True, text=True,
        )
        self.assertEqual(expected_js.returncode, 0, expected_js.stderr)
        expected = json.loads(expected_js.stdout)

        lua_bin = os.environ.get("LUA_BIN") or shutil.which("lua5.1") or shutil.which("lua")
        self.assertIsNotNone(lua_bin, "lua5.1 binary required via LUA_BIN or PATH")
        lua_run = subprocess.run(
            [lua_bin, "tests/lua/dump_gen_data_json.lua"],
            cwd=str(ROOT), capture_output=True, text=True,
        )
        self.assertEqual(lua_run.returncode, 0, lua_run.stdout + lua_run.stderr)
        actual = json.loads(lua_run.stdout)
        self.assertEqual(len(actual.get("dialects", [])), 8)
        self.assertEqual(len(actual.get("union", [])), 100)
        self.assertEqual(actual, expected)


if __name__ == "__main__":
    unittest.main()
