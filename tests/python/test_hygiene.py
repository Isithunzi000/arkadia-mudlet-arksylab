import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))

import check_hygiene  # noqa: E402


class HygieneTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.base = Path(self.tmp.name)

    def write(self, rel, data):
        p = self.base / rel
        p.parent.mkdir(parents=True, exist_ok=True)
        if isinstance(data, str):
            data = data.encode("utf-8")
        p.write_bytes(data)
        return p

    def issues(self):
        return check_hygiene.find_issues(str(self.base))

    def test_clean_ascii_files_pass(self):
        self.write("src/mod.lua", "return { value = 1 }\n")
        self.write("scripts/run.py", "print('ok')\n")
        self.write("docs/note.md", "Dokumentacja z polskimi znakami: \u0105\u0119\u0107\u0142\u0144\u00f3\u015b\u017a\u017c\n")
        self.assertEqual(self.issues(), [])

    def test_non_ascii_rejected_in_code_allowed_in_markdown(self):
        self.write("src/mod.lua", "-- komentarz: \u017c\u00f3\u0142\u0107\n")
        self.write("scripts/run.py", "# znak \u0105\n")
        issues = self.issues()
        self.assertEqual(len(issues), 2, issues)
        for line in issues:
            self.assertTrue(all(32 <= ord(c) < 127 for c in line), line)
            self.assertIn("non-ascii", line)

    def test_secret_patterns_detected(self):
        cases = [
            "github_" + "pat_" + ("A" * 32),
            "gh" + "p_" + ("b" * 30),
            "gh" + "s_" + ("c" * 30),
            "AKIA" + ("1" * 16),
            "-----BEGIN " + "OPENSSH " + "PRIVATE KEY-----",
            "https://x-access-" + "token:abc123@github.com/x/y.git",
            "sb_" + "secret_" + ("z" * 20),
        ]
        for idx, token in enumerate(cases):
            self.write("f%d.txt" % idx, "prefix " + token + " suffix\n")
        issues = self.issues()
        self.assertEqual(len(issues), len(cases), issues)
        for line in issues:
            for token in cases:
                self.assertNotIn(token, line, "issue text must not repeat secret")

    def test_profanity_detected_case_insensitive(self):
        w1 = "ku" + "rwa"
        w2 = "pier" + "dolic"
        w3 = "ch" + "uj"
        w4 = "f" + "uck"
        self.write("a.lua", '-- ' + w1.upper() + ' off\n')
        self.write("b.lua", 'local x = "' + w2 + '"\n')
        self.write("c.txt", "Some " + w3 + " and " + w4 + " words\n")
        issues = self.issues()
        self.assertEqual(len(issues), 3, issues)
        for line in issues:
            self.assertNotIn(w1, line.lower())
            self.assertNotIn(w2, line.lower())

    def test_forbidden_sandbox_paths_and_private_repo_name_detected(self):
        p1 = "/" + "mnt/" + "agents/work/x"
        r1 = "arkadia-old-" + "sources"
        self.write("a.py", 'path = "' + p1 + '"\n')
        self.write("b.md", "repo " + r1 + "\n")
        issues = self.issues()
        self.assertEqual(len(issues), 2, issues)

    def test_binary_files_and_ignored_dirs_skipped(self):
        self.write("assets/blob.bin", b"\x00\xff\x89PNG\r\n\x1a\n" + b"\xff" * 64)
        self.write("vendor_cache/bad.lua", "kur" + "wa\n")
        self.write("build/bad.lua", "github_" + "pat_" + "A" * 32 + "\n")
        self.assertEqual(self.issues(), [])

    def test_cli_exit_codes(self):
        self.write("ok.py", "x = 1\n")
        self.assertEqual(check_hygiene.main(["--root", str(self.base)]) or 0, 0)
        self.write("bad.py", "bad = '" + "ku" + "rwa" + "'\n")
        self.assertEqual(check_hygiene.main(["--root", str(self.base)]), 1)

    def test_english_words_containing_stems_do_not_false_positive(self):
        self.write('LICENSE', 'recipients recipient receive governing\n')
        self.assertEqual(self.issues(), [])

    def test_current_repository_tree_is_clean(self):
        self.assertEqual(check_hygiene.find_issues(str(ROOT)), [])


if __name__ == "__main__":
    unittest.main()
