import hashlib
import random
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))

import run_lua_tests  # noqa: E402

SCRYPT_DRIVER = (
    "local root, inPath, outPath = ...\n"
    "package.path = root .. '/src/?.lua;' .. root .. '/src/?/init.lua;' .. package.path\n"
    "local nl = require('arksylab.native_loader')\n"
    "local m, err = nl.load({ baseDir = root .. '/build/native' })\n"
    "assert(m ~= nil, err)\n"
    "local fin = io.open(inPath, 'rb')\n"
    "local fout = io.open(outPath, 'wb')\n"
    "for line in fin:lines() do\n"
    "  line = line:gsub('\\r$', '')\n"
    "  local ph, sh, n, r, p, dk = line:match('^(%x*)|(%x*)|(%d+)|(%d+)|(%d+)|(%d+)$')\n"
    "  assert(ph ~= nil, 'bad line format')\n"
    "  local pass = (ph:gsub('%x%x', function(cc) return string.char(tonumber(cc, 16)) end))\n"
    "  local salt = (sh:gsub('%x%x', function(cc) return string.char(tonumber(cc, 16)) end))\n"
    "  local out = assert(m.scrypt(pass, salt, tonumber(n), tonumber(r), tonumber(p), tonumber(dk)))\n"
    "  fout:write((out:gsub('.', function(c) return string.format('%02x', string.byte(c)) end)), '\\n')\n"
    "end\nfin:close()\nfout:close()\n"
)

SHA_DRIVER = (
    "local root, inPath = ...\n"
    "package.path = root .. '/src/?.lua;' .. root .. '/src/?/init.lua;' .. package.path\n"
    "local sha = require('arksylab.sha256')\n"
    "local fin = io.open(inPath, 'rb')\n"
    "for line in fin:lines() do\n"
    "  line = line:gsub('\\r$', '')\n"
    "  local f = assert(io.open(line, 'rb'))\n"
    "  print(sha.hashHex(f:read('*a')))\n"
    "  f:close()\n"
    "end\nfin:close()\n"
)


class NativeParityTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.lua_bin = run_lua_tests.find_lua_bin(ROOT)
        proc = subprocess.run(
            [sys.executable, str(ROOT / "scripts" / "build_native.py")],
            cwd=str(ROOT), capture_output=True, text=True,
        )
        if proc.returncode != 0:
            raise AssertionError("build_native failed: " + proc.stdout + proc.stderr)

    def test_native_scrypt_matches_hashlib_on_binary_and_parameter_matrix(self):
        rng = random.Random(424242)
        params = [
            (16, 1, 1, 32),
            (32, 1, 2, 16),
            (64, 2, 1, 64),
            (128, 4, 3, 24),
            (256, 8, 2, 40),
            (1024, 8, 16, 64),
            (512, 16, 1, 64),
            (1024, 4, 2, 17),
            (32768, 8, 1, 32),
        ]
        for _ in range(12):
            n = 2 ** rng.randint(3, 10)
            r = rng.choice([1, 2, 3, 4, 8])
            p = rng.choice([1, 2, 3, 4])
            dk = rng.choice([16, 24, 32, 48, 64])
            params.append((n, r, p, dk))

        cases = []
        for n, r, p, dk in params:
            pw_len = rng.choice([0, 1, 15, 31, 64, 100])
            salt_len = rng.choice([0, 8, 16, 37])
            pw = bytes(rng.randint(0, 255) for _ in range(pw_len))
            salt = bytes(rng.randint(0, 255) for _ in range(salt_len))
            cases.append((pw, salt, n, r, p, dk))

        with tempfile.TemporaryDirectory() as tmp:
            in_p = Path(tmp) / "in.txt"
            out_p = Path(tmp) / "out.txt"
            d_p = Path(tmp) / "run.lua"
            in_p.write_text(
                "\n".join(
                    "%s|%s|%d|%d|%d|%d" % (pw.hex(), salt.hex(), n, r, p, dk)
                    for pw, salt, n, r, p, dk in cases
                ) + "\n",
                encoding="ascii",
                newline="\n",
            )
            d_p.write_text(SCRYPT_DRIVER, encoding="ascii")
            proc = subprocess.run(
                [self.lua_bin, str(d_p), str(ROOT), str(in_p), str(out_p)],
                capture_output=True, text=True,
            )
            self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)
            out_lines = out_p.read_text(encoding="ascii").splitlines()
            self.assertEqual(len(out_lines), len(cases))
            for (pw, salt, n, r, p, dk), got_hex in zip(cases, out_lines):
                exp_hex = hashlib.scrypt(
                    pw, salt=salt, n=n, r=r, p=p, dklen=dk, maxmem=256 * 1024 * 1024
                ).hex()
                self.assertEqual(got_hex, exp_hex, "scrypt mismatch for N=%d r=%d p=%d" % (n, r, p))

    def test_pure_lua_sha256_matches_hashlib_on_random_files(self):
        rng = random.Random(998877)
        sizes = [0, 1, 55, 56, 63, 64, 65, 119, 120, 127, 128, 129, 1024, 65536, 200000]
        with tempfile.TemporaryDirectory() as tmp:
            paths, expected = [], []
            for idx, size in enumerate(sizes):
                data = bytes(rng.randint(0, 255) for _ in range(size))
                fp = Path(tmp) / ("blob_%d.bin" % idx)
                fp.write_bytes(data)
                paths.append(str(fp).replace("\\", "/"))
                expected.append(hashlib.sha256(data).hexdigest())
            in_p = Path(tmp) / "paths.txt"
            in_p.write_text("\n".join(paths) + "\n", encoding="ascii", newline="\n")
            d_p = Path(tmp) / "sha.lua"
            d_p.write_text(SHA_DRIVER, encoding="ascii")
            proc = subprocess.run(
                [self.lua_bin, str(d_p), str(ROOT), str(in_p)],
                capture_output=True, text=True,
            )
            self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)
            got = proc.stdout.strip().splitlines()
            self.assertEqual(got, expected)

    def test_windows_lua_build_compiles_main_without_dllimport_macro(self):
        import build_native
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            src = root / "lua_src"
            src.mkdir()
            for name in ("lua.c", "lapi.c", "lauxlib.c"):
                (src / name).write_text("int dummy;\n", encoding="ascii")
            recorded = []
            orig_run = build_native.run_cmd
            orig_ensure = build_native.ensure_lua_source

            def fake_run(cmd):
                recorded.append(list(cmd))
                if "-o" in cmd:
                    out = Path(cmd[cmd.index("-o") + 1])
                    out.parent.mkdir(parents=True, exist_ok=True)
                    out.write_bytes(b"fake-binary")
                return None

            build_native.run_cmd = fake_run
            build_native.ensure_lua_source = lambda r=None: src
            try:
                out_bin = build_native.build_test_lua(root, "windows")
            finally:
                build_native.run_cmd = orig_run
                build_native.ensure_lua_source = orig_ensure

            main_cmds = [c for c in recorded if any(x.endswith("lua.c") and not x.endswith("lapi.c") for x in c)]
            lib_cmds = [c for c in recorded if any(x.endswith("lapi.c") for x in c)]
            self.assertTrue(main_cmds, "lua.c compile command not recorded")
            self.assertTrue(lib_cmds, "lapi.c compile command not recorded")
            for c in main_cmds:
                self.assertNotIn("-DLUA_BUILD_AS_DLL", c, "lua.c must not use dllimport for its own symbols")
            self.assertTrue(any("-DLUA_BUILD_AS_DLL" in c for c in lib_cmds))
            link_cmds = [c for c in recorded if "-o" in c and str(out_bin) in c]
            self.assertTrue(link_cmds, "final link command producing lua.exe missing")
            for c in link_cmds:
                self.assertNotIn("-DLUA_BUILD_AS_DLL", c)

    def test_drivers_accept_crlf_line_endings_on_all_platforms(self):
        with tempfile.TemporaryDirectory() as tmp:
            d_p = Path(tmp) / "crlf_scrypt.lua"
            d_p.write_bytes(SCRYPT_DRIVER.encode("ascii"))
            in_p = Path(tmp) / "in_crlf.txt"
            out_p = Path(tmp) / "out_crlf.txt"
            # Explicit CRLF bytes independent of host OS newline translation.
            in_p.write_bytes(b"70617373|73616c74|16|1|1|16\r\n")
            proc = subprocess.run(
                [self.lua_bin, str(d_p), str(ROOT), str(in_p), str(out_p)],
                capture_output=True, text=True,
            )
            self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)
            got = out_p.read_text(encoding="ascii").strip()
            self.assertEqual(got, hashlib.scrypt(b"pass", salt=b"salt", n=16, r=1, p=1, dklen=16).hex())

            sha_d = Path(tmp) / "crlf_sha.lua"
            sha_d.write_bytes(SHA_DRIVER.encode("ascii"))
            blob = Path(tmp) / "blob.bin"
            blob.write_bytes(b"abc")
            sha_in = Path(tmp) / "sha_in.txt"
            sha_in.write_bytes((str(blob).replace("\\", "/") + "\r\n").encode("ascii"))
            proc2 = subprocess.run(
                [self.lua_bin, str(sha_d), str(ROOT), str(sha_in)],
                capture_output=True, text=True,
            )
            self.assertEqual(proc2.returncode, 0, proc2.stdout + proc2.stderr)
            self.assertEqual(proc2.stdout.strip(), hashlib.sha256(b"abc").hexdigest())


if __name__ == "__main__":
    unittest.main()
