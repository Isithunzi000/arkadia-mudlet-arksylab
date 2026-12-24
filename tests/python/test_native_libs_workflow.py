import unittest
from pathlib import Path

import yaml

ROOT = Path(__file__).resolve().parents[2]
WF_DIR = ROOT / ".github" / "workflows"
CHECKOUT_PIN = "actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1"
UPLOAD_PIN = "actions/upload-artifact@65462800fd760344b1a7b4382951275a0abb4808"
DOWNLOAD_PIN = "actions/download-artifact@d3f86a106a0bac45b974a628896c90dbdf5c8093"


def load_yaml(name):
    raw = (WF_DIR / name).read_text(encoding="ascii")
    return raw, yaml.safe_load(raw)


class NativeLibsWorkflowTests(unittest.TestCase):
    def test_native_libs_reusable_workflow_builds_and_probes_all_targets(self):
        raw, doc = load_yaml("native-libs.yml")
        self.assertIn("workflow_call", doc.get("on") or doc.get(True) or {})
        build = doc["jobs"]["build"]
        plats = {item["plat"] for item in build["strategy"]["matrix"]["include"]}
        self.assertEqual(plats, {"linux", "windows", "macos"})
        build_steps = build["steps"]
        runs = "\n".join(str(s.get("run", "")) for s in build_steps)
        self.assertIn("scripts/build_native.py --platform", runs)
        uses = [str(s.get("uses", "")) for s in build_steps]
        self.assertIn(CHECKOUT_PIN, uses)
        self.assertTrue(any(u == UPLOAD_PIN for u in uses))
        for s in build_steps:
            if s.get("uses") == UPLOAD_PIN:
                self.assertEqual(s["with"]["if-no-files-found"], "error")

        probe = doc["jobs"]["probe-offline"]
        entries = probe["strategy"]["matrix"]["include"]
        self.assertEqual(len(entries), 4)
        expected = {
            "Mudlet-5.0.1-linux-x64.AppImage.tar": "fb0d5a0aca3f0f09ed0279598dbc5832122ae7c6a9c17b898a4b3be28288e667",
            "Mudlet-5.0.1-windows-64-installer.exe": "0a34dd9fd1254c143623e67d7fec6182c279ac867b4e8269d7eeaa351b34f2e3",
            "Mudlet-5.0.1-arm64.dmg": "1727fa51fe0ca388d95930bdf88be34e2d9314c148f1ee2d78331e6a4812bfd0",
            "Mudlet-5.0.1-x86_64.dmg": "be527a250a9fba3cac35d3e141800e2f05df11d53b524df86625e10ff6efa3e3",
        }
        self.assertEqual({e["archive"] for e in entries}, set(expected))
        for e in entries:
            self.assertEqual(e["sha256"], expected[e["archive"]])
            self.assertIn(e["os"], ("ubuntu-22.04", "ubuntu-latest", "windows-latest", "macos-latest", "macos-15-intel"))
        p_steps = probe["steps"]
        p_uses = [s.get("uses") for s in p_steps if "uses" in s]
        self.assertEqual(p_uses.count(DOWNLOAD_PIN), 3)
        p_runs = "\n".join(str(s.get("run", "")) for s in p_steps)
        self.assertIn("scripts/prepare_official_mudlet.py", p_runs)
        self.assertIn("tests/native/native_bundle_probe.py", p_runs)
        self.assertIn("scripts/build_mpackage.py", p_runs)
        self.assertNotIn("Gmcp_msgs", raw)

    def test_callers_invoke_native_libs_and_download_before_packaging(self):
        cases = [
            ("validate.yml", "validate"),
            ("tests.yml", "test"),
            ("native-mudlet.yml", "native-mudlet"),
            ("release.yml", "release"),
        ]
        for fname, job_name in cases:
            with self.subTest(workflow=fname):
                _, doc = load_yaml(fname)
                jobs = doc["jobs"]
                call_job = jobs.get("native-libs")
                self.assertIsNotNone(call_job, "native-libs caller job missing")
                self.assertEqual(call_job.get("uses"), "./.github/workflows/native-libs.yml")
                pkg_job = jobs[job_name]
                needs = pkg_job.get("needs")
                needs_list = needs if isinstance(needs, list) else [needs]
                self.assertIn("native-libs", needs_list)
                steps = pkg_job["steps"]
                dl_indices = [
                    i for i, s in enumerate(steps)
                    if s.get("uses") == DOWNLOAD_PIN
                    and str(s.get("with", {}).get("name", "")).startswith("native-")
                ]
                self.assertEqual(len(dl_indices), 3, "expected 3 native download steps")
                dl_names = {steps[i]["with"]["name"] for i in dl_indices}
                self.assertEqual(dl_names, {"native-linux", "native-windows", "native-macos"})
                first_pkg_idx = next(
                    i for i, s in enumerate(steps)
                    if "build_mpackage.py" in str(s.get("run", ""))
                )
                self.assertGreater(first_pkg_idx, max(dl_indices), "native downloads must precede mpackage build")
                self.assertIn(CHECKOUT_PIN, [s.get("uses") for s in steps if "uses" in s])


if __name__ == "__main__":
    unittest.main()
