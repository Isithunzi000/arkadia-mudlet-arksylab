import os
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
import zipfile
import xml.dom.minidom
from pathlib import Path

import yaml

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))

import run_lua_tests  # noqa: E402


def run_cmd(args, env=None, cwd=None):
    proc_env = dict(os.environ)
    if env:
        proc_env.update(env)
    return subprocess.run(args, cwd=str(cwd or ROOT), env=proc_env, capture_output=True, text=True, timeout=120)


class PackageArtifactsTests(unittest.TestCase):
    def test_version_and_build_lua_sources_valid(self):
        v = (ROOT / "src" / "arksylab" / "version.lua").read_text(encoding="ascii")
        b = (ROOT / "src" / "arksylab" / "build.lua").read_text(encoding="ascii")
        mv = re.search(r'local ARKSYLAB_VERSION = "(\d+\.\d+\.\d+)"', v)
        mb = re.search(r'local ARKSYLAB_BUILD\s+= "(\d{2}-\d{2}-\d{4})"', b)
        self.assertIsNotNone(mv, "version.lua ARKSYLAB_VERSION pattern missing")
        self.assertIsNotNone(mb, "build.lua ARKSYLAB_BUILD pattern missing")
        self.assertEqual(mv.group(1), "1.0.6", "release version must be 1.0.6")

    def test_build_xml_deterministic_valid_and_complete(self):
        with tempfile.TemporaryDirectory() as t1, tempfile.TemporaryDirectory() as t2:
            p1 = run_cmd([sys.executable, "scripts/build_xml.py", "--out-dir", t1])
            self.assertEqual(p1.returncode, 0, p1.stdout + p1.stderr)
            p2 = run_cmd([sys.executable, "scripts/build_xml.py", "--out-dir", t2])
            self.assertEqual(p2.returncode, 0, p2.stdout + p2.stderr)
            x1 = Path(t1, "arkadia_mudlet_arksylab.xml")
            x2 = Path(t2, "arkadia_mudlet_arksylab.xml")
            self.assertTrue(x1.is_file())
            self.assertEqual(x1.read_bytes(), x2.read_bytes(), "XML generation must be byte-identical")
            dom = xml.dom.minidom.parse(str(x1))
            names = [n.firstChild.data for n in dom.getElementsByTagName("name")]
            self.assertEqual(names[-1], "zz_bootstrap", "zz_bootstrap must be last Script block")
            scripts = [s.firstChild.data if s.firstChild else "" for s in dom.getElementsByTagName("script")]
            joined = "\n".join(scripts)
            self.assertIn('local PLUGIN_VERSION = "1.0.6"', joined)
            preloads = re.findall(r'package\.preload\["([^"]+)"\]', joined)
            expected = []
            for p in sorted((ROOT / "src" / "arksylab").rglob("*.lua")):
                rel = p.relative_to(ROOT / "src" / "arksylab").with_suffix("")
                expected.append("arksylab." + str(rel).replace(os.sep, "."))
            self.assertEqual(sorted(preloads), sorted(expected), "all src/arksylab lua files preloaded 1:1")

    def test_mpackage_double_build_determinism_and_config_contract(self):
        with tempfile.TemporaryDirectory() as t1, tempfile.TemporaryDirectory() as t2:
            for t in (t1, t2):
                p = run_cmd([sys.executable, "scripts/build_mpackage.py", "--out-dir", t])
                self.assertEqual(p.returncode, 0, p.stdout + p.stderr)
            m1 = Path(t1, "arkadia_mudlet_arksylab.mpackage")
            m2 = Path(t2, "arkadia_mudlet_arksylab.mpackage")
            self.assertTrue(m1.is_file() and m2.is_file())
            self.assertEqual(m1.read_bytes(), m2.read_bytes(), "mpackage bytes must be identical")
            with zipfile.ZipFile(m1) as zf:
                names = zf.namelist()
                self.assertEqual(len(names), 9)
                for plat in ("linux", "macos", "windows"):
                    self.assertIn(f"native/{plat}/manifest.lua", names)
                self.assertTrue(all(n in names for n in ["config.lua", "arkadia_mudlet_arksylab.xml", "LICENSE"]))
                for info in zf.infolist():
                    self.assertEqual(info.date_time, (1980, 1, 1, 0, 0, 0))
                    self.assertEqual(info.compress_type, zipfile.ZIP_DEFLATED)
                cfg_raw = zf.read("config.lua")
                cfg = cfg_raw.decode("utf-8")
            self.assertIn('mpackage = "arkadia_mudlet_arksylab"', cfg)
            self.assertIn('author = "Isithunzi000"', cfg)
            self.assertIn('version = "1.0.6"', cfg)
            self.assertIn('title = "ArkSylab"', cfg)
            expected_desc = (
                "ArkSylab - sylabowy kamufla\u017c mowy do gry Arkadia MUD (arkadia.rpg.pl) dla klienta Mudlet. "
                "ArkSylab - syllabic speech steganography for Arkadia MUD (arkadia.rpg.pl), Mudlet client."
            )
            self.assertIn('description = "' + expected_desc + '"\n', cfg)
            self.assertIn(b'kamufla\xc5\xbc', cfg_raw)
            lua_bin = run_lua_tests.find_lua_bin(ROOT)
            with tempfile.TemporaryDirectory() as tdesc:
                cfg_file = Path(tdesc, "config.lua")
                cfg_file.write_bytes(cfg_raw)
                exp_file = Path(tdesc, "expected.txt")
                exp_file.write_bytes(expected_desc.encode("utf-8"))
                chk_lua = Path(tdesc, "check.lua")
                chk_lua.write_text(
                    'dofile(arg[1])\n'
                    'local f = io.open(arg[2], "rb"); local exp = f:read("*a"); f:close()\n'
                    'assert(description == exp, "config.lua description mismatch in Lua 5.1")\n'
                    'assert(mpackage == "arkadia_mudlet_arksylab" and version == "1.0.6")\n'
                    'print("LUA_CONFIG_DESC_OK")\n', encoding="ascii")
                rlua = subprocess.run([lua_bin, str(chk_lua), str(cfg_file), str(exp_file)],
                                      capture_output=True, text=True, timeout=30)
                self.assertEqual(rlua.returncode, 0, rlua.stdout + rlua.stderr)
                self.assertIn("LUA_CONFIG_DESC_OK", rlua.stdout)
            self.assertIsNone(re.search(r"^created\s*=", cfg, re.MULTILINE))
            chk = run_cmd([sys.executable, "scripts/build_mpackage.py", "--check"])
            self.assertEqual(chk.returncode, 0, chk.stdout + chk.stderr)

    def test_metadata_script_and_release_notes_consistency(self):
        proc = run_cmd([sys.executable, "scripts/check_metadata.py"])
        self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)
        rel = (ROOT / "docs" / "RELEASES.md").read_text(encoding="utf-8")
        self.assertIn("\n## v1.0.5\n", "\n" + rel)
        self.assertIn("\n## v1.0.6\n", "\n" + rel)
        readme = (ROOT / "README.md").read_text(encoding="utf-8")
        for section in ["## Instalacja", "## Wysy\u0142ka i odbi\xf3r", "## Komendy `/arksylab`",
                        "## Ostrze\u017cenia", "## Licencja"]:
            self.assertIn(section, readme)
        self.assertNotIn("Status projektu", readme)
        self.assertNotIn("Wersja:", readme)
        self.assertNotIn("1.0.2", readme)
        self.assertNotIn("1.0.3", readme)
        self.assertNotIn("1.0.4", readme)
        self.assertNotIn("1.0.6", readme)
        self.assertIn("/arksylab aktualizuj", readme)
        self.assertTrue(readme.rstrip().split("\n## ")[-1].startswith("Licencja"), "Licencja must be the last section")
        self.assertIn("arkadia.rpg.pl", readme)

    def test_stamp_build_date_idempotency_and_pattern_guard(self):
        import stamp_build_date
        with tempfile.TemporaryDirectory() as tmp:
            dst = Path(tmp, "build.lua")
            dst.write_text('local ARKSYLAB_BUILD   = "01-01-2020"\n', encoding="ascii")
            rx = stamp_build_date.TARGETS[0][1]
            tmpl = stamp_build_date.TARGETS[0][2]
            changed = stamp_build_date.stamp_file(tmp, "build.lua", rx, tmpl, today="23-12-2026")
            self.assertTrue(changed)
            self.assertIn('local ARKSYLAB_BUILD   = "23-12-2026"', dst.read_text(encoding="ascii"))
            again = stamp_build_date.stamp_file(tmp, "build.lua", rx, tmpl, today="23-12-2026")
            self.assertFalse(again, "same day stamp is a no-op")
            for bad in ['-- no stamp here\n', 'local ARKSYLAB_BUILD   = "01-01-2020"\nlocal ARKSYLAB_BUILD   = "02-01-2020"\n']:
                dst.write_text(bad, encoding="ascii")
                with self.assertRaises(SystemExit):
                    stamp_build_date.stamp_file(tmp, "build.lua", rx, tmpl, today="23-12-2026")

    def test_release_workflow_guards_notes_determinism_and_assets(self):
        wf = ROOT / ".github" / "workflows" / "release.yml"
        self.assertTrue(wf.is_file(), "release.yml missing")
        raw = wf.read_text(encoding="ascii")
        doc = yaml.safe_load(raw)
        steps = doc["jobs"]["release"]["steps"]
        guard = next(s for s in steps if "ARKSYLAB_VERSION" in str(s.get("run", "")))
        notes = next(s for s in steps if s.get("id") == "notes")
        det = "\n".join(str(s.get("run", "")) for s in steps)
        self.assertIn("sha256sum", det)
        self.assertIn("gh release create", det)
        self.assertIn("--clobber", det)
        self.assertIn("ArkSylab $TAG", det)
        for asset in ("arkadia_mudlet_arksylab.mpackage", "arkadia_mudlet_arksylab.xml", "latest.json"):
            self.assertIn(asset, det)
        self.assertIn('"tag_name"', det)
        self.assertNotIn("api.github.com", raw)
        self.assertNotIn("packages.mudlet.org", raw)
        self.assertNotIn("arkadia-mpackage", raw)

        for tag, expect_ok in (("v1.0.6", True), ("v1.0.5", False), ("v1.0.4", False), ("v1.0.3", False), ("v1.0.2", False), ("v9.9.9", False), ("1.0.6", False)):
            r = run_cmd(["bash", "-c", guard["run"]], env={"TAG": tag})
            self.assertEqual(r.returncode == 0, expect_ok, "guard for tag %s: %s" % (tag, r.stdout + r.stderr))
        for tag, expect_ok in (("v1.0.6", True), ("v1.0.5", True), ("v9.9.9", False)):
            with tempfile.NamedTemporaryFile(delete=False) as tf:
                out_path = tf.name
            try:
                r = run_cmd(["bash", "-c", notes["run"]], env={"TAG": tag, "GITHUB_OUTPUT": out_path})
                self.assertEqual(r.returncode == 0, expect_ok, "notes for %s: %s" % (tag, r.stdout + r.stderr))
                if expect_ok:
                    content = Path(out_path).read_text(encoding="utf-8")
                    self.assertIn("notes<<", content)
                    self.assertIn("GMCP", content)
            finally:
                os.unlink(out_path)

    def test_validate_and_tests_workflows_have_package_gates(self):
        val = ROOT / ".github" / "workflows" / "validate.yml"
        self.assertTrue(val.is_file(), "validate.yml missing")
        val_raw = val.read_text(encoding="ascii")
        yaml.safe_load(val_raw)
        self.assertIn("scripts/build_xml.py", val_raw)
        self.assertIn("scripts/validate_xml.py", val_raw)
        self.assertIn("scripts/build_mpackage.py --check", val_raw)
        self.assertIn("actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1", val_raw)
        t_raw = (ROOT / ".github" / "workflows" / "tests.yml").read_text(encoding="ascii")
        t_doc = yaml.safe_load(t_raw)
        test_runs = "\n".join(str(s.get("run", "")) for s in t_doc["jobs"]["test"]["steps"])
        for script in ("scripts/build_xml.py", "scripts/validate_xml.py", "scripts/build_mpackage.py --check",
                       "scripts/check_metadata.py"):
            self.assertIn(script, test_runs)
        self.assertIn("native", t_doc["jobs"])
        n_raw = (ROOT / ".github" / "workflows" / "native-mudlet.yml").read_text(encoding="ascii")
        n_doc = yaml.safe_load(n_raw)
        self.assertEqual(n_doc["name"], "Native Mudlet 5.1.2 tests")
        self.assertIn("Mudlet-5.1.2", n_raw)
        self.assertNotIn("Mudlet-5.0.1", n_raw)

    def test_built_package_xml_boots_and_reloads_in_pure_lua(self):
        lua_bin = run_lua_tests.find_lua_bin(ROOT)
        self.assertTrue(lua_bin and os.path.isfile(lua_bin), "PUC Lua 5.1 binary required for XML boot test")
        with tempfile.TemporaryDirectory() as tmp:
            m_out = Path(tmp, "pkg")
            m_out.mkdir()
            p = run_cmd([sys.executable, "scripts/build_mpackage.py", "--out-dir", str(m_out)])
            self.assertEqual(p.returncode, 0, p.stdout + p.stderr)
            pkg_path = m_out / "arkadia_mudlet_arksylab.mpackage"
            self.assertTrue(pkg_path.is_file())
            extracted = Path(tmp, "extracted.xml")
            with zipfile.ZipFile(pkg_path) as zf:
                extracted.write_bytes(zf.read("arkadia_mudlet_arksylab.xml"))
            env = dict(os.environ)
            env["LUA_BIN"] = lua_bin
            r = subprocess.run(
                [lua_bin, str(ROOT / "tests" / "lua" / "xml_boot_driver.lua"), str(extracted)],
                cwd=str(ROOT), env=env, capture_output=True, text=True, timeout=120,
            )
            self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
            self.assertIn("XML_BOOT_OK", r.stdout)
            self.assertIn("XML_RELOAD_OK", r.stdout)


if __name__ == "__main__":
    unittest.main()
