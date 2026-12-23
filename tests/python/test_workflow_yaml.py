import unittest
from pathlib import Path

import yaml

ROOT = Path(__file__).resolve().parents[2]


class WorkflowYamlTests(unittest.TestCase):
    def test_tests_workflow_parses_and_has_valid_steps(self):
        yml_path = ROOT / ".github" / "workflows" / "tests.yml"
        text = yml_path.read_text(encoding="utf-8")
        try:
            doc = yaml.safe_load(text)
        except Exception as exc:
            self.fail("workflow yaml invalid: %s" % type(exc).__name__)
        self.assertIsInstance(doc, dict)
        self.assertIsInstance(doc.get("jobs"), dict)
        job = doc["jobs"].get("test")
        self.assertIsInstance(job, dict)
        steps = job.get("steps")
        self.assertIsInstance(steps, list)
        self.assertGreater(len(steps), 0)
        for idx, step in enumerate(steps):
            self.assertIsInstance(step, dict, "step %d not a mapping" % idx)
            if "run" in step:
                self.assertIs(type(step["run"]), str, "run must be string at step %d" % idx)
            if "uses" in step:
                self.assertIs(type(step["uses"]), str, "uses must be string at step %d" % idx)

    def test_lua_build_flags_enable_dlopen_without_readline(self):
        yml = (ROOT / ".github" / "workflows" / "tests.yml").read_text(encoding="utf-8")
        self.assertIn("LUA_USE_DLOPEN", yml)
        self.assertIn("-ldl", yml)
        self.assertIn("package.loadlib", yml)
        self.assertNotIn("make -C", yml.split("lua-5.1.5")[2] if len(yml.split("lua-5.1.5")) > 2 else "")

    def test_native_matrix_job_and_build_steps_present(self):
        yml = (ROOT / ".github" / "workflows" / "tests.yml").read_text(encoding="utf-8")
        try:
            doc = yaml.safe_load(yml)
        except Exception as exc:
            self.fail("workflow yaml invalid: %s" % type(exc).__name__)
        jobs = doc.get("jobs") or {}
        self.assertIn("native", jobs, "native matrix job missing")
        matrix_os = (jobs["native"].get("strategy", {}).get("matrix", {}) or {}).get("os", [])
        self.assertEqual(set(matrix_os), {"ubuntu-latest", "windows-latest", "macos-latest"})
        native_runs = " ".join(str(s.get("run", "")) for s in jobs["native"].get("steps", []))
        self.assertIn("scripts/build_native.py", native_runs)
        self.assertIn("--with-lua", native_runs)
        self.assertIn("scripts/run_lua_tests.py", native_runs)
        test_runs = " ".join(str(s.get("run", "")) for s in jobs["test"].get("steps", []))
        self.assertIn("scripts/build_native.py", test_runs)
        self.assertIn("scripts/run_lua_tests.py", test_runs)

    def test_cross_language_step_runs_after_lua_and_native_build_with_lua_bin(self):
        yml = (ROOT / ".github" / "workflows" / "tests.yml").read_text(encoding="utf-8")
        doc = yaml.safe_load(yml)
        steps = doc["jobs"]["test"]["steps"]
        idx_cross = next(i for i, s in enumerate(steps) if "tests/node_cross/*.test.mjs" in str(s.get("run", "")))
        idx_lua = next(i for i, s in enumerate(steps) if str(s.get("name", "")).startswith("Build PUC Lua"))
        idx_native = next(i for i, s in enumerate(steps) if str(s.get("name", "")) == "Build native KDF helper")
        idx_fetch = next(i for i, s in enumerate(steps) if "scripts/fetch_library.py" in str(s.get("run", "")))
        self.assertGreater(idx_cross, max(idx_lua, idx_native, idx_fetch))
        self.assertIn("LUA_BIN", steps[idx_cross].get("env", {}))


if __name__ == "__main__":
    unittest.main()
