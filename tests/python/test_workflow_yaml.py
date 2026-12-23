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


if __name__ == "__main__":
    unittest.main()
