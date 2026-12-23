import hashlib
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))

import run_lua_tests  # noqa: E402

DRIVER = r"""
local root, inPath, outPath, mode = ...
package.path = root .. '/src/?.lua;' .. root .. '/src/?/init.lua;' .. package.path
local sl = require('arksylab.scrypt_lua')
local fin = io.open(inPath, 'rb')
local fout = io.open(outPath, 'wb')
local function unhex(h)
  return (h:gsub('%x%x', function(cc) return string.char(tonumber(cc, 16)) end))
end
for line in fin:lines() do
  line = line:gsub('\r$', '')
  if line ~= '' then
    local ph, sh, n, r, p, dk = line:match('^(%x*)|(%x*)|(%d+)|(%d+)|(%d+)|(%d+)$')
    assert(ph ~= nil, 'bad line')
    local pw, salt = unhex(ph), unhex(sh)
    local params = { N = tonumber(n), r = tonumber(r), p = tonumber(p), dkLen = tonumber(dk) }
    if mode == 'matrix' then
      local ks = sl.scryptSync(pw, salt, params)
      local task = sl.create(pw, salt, params, { romixIters = 3, pbBlocks = 2 })
      local done, kt
      local steps = 0
      while not done do
        done, kt = task:slice()
        assert(task.lastSliceRomix <= 3 and task.lastSlicePb <= 2, 'slice budget exceeded')
        steps = steps + 1
        assert(steps < 1000000)
      end
      assert(ks == kt, 'sync vs sliced mismatch')
      fout:write((ks:gsub('.', function(c) return string.format('%02x', string.byte(c)) end)), '\n')
    else
      -- Production fallback B run driven by default slice budgets.
      local task = sl.create(pw, salt, params)
      local maxRm, maxPb, totalRm, slices = 0, 0, 0, 0
      local done, kt = false, nil
      while not done do
        done, kt = task:slice()
        local rm = task.lastSliceRomix or 0
        local pb = task.lastSlicePb or 0
        if rm > maxRm then maxRm = rm end
        if pb > maxPb then maxPb = pb end
        totalRm = totalRm + rm
        slices = slices + 1
        assert(slices < 1000000, 'too many slices')
      end
      local hex = (kt:gsub('.', function(c) return string.format('%02x', string.byte(c)) end))
      fout:write(hex .. '|' .. tostring(maxRm) .. '|' .. tostring(maxPb) .. '|' .. tostring(totalRm) .. '|' .. tostring(slices) .. '\n')
    end
  end
end
fin:close()
fout:close()
"""


class ScryptLuaParityTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.lua_bin = run_lua_tests.find_lua_bin(ROOT)

    def run_lua(self, tmp, mode, rows):
        in_p = Path(tmp) / "in.txt"
        out_p = Path(tmp) / "out.txt"
        d_p = Path(tmp) / "driver.lua"
        in_p.write_text("\n".join(rows) + "\n", encoding="ascii", newline="\n")
        d_p.write_text(DRIVER, encoding="ascii", newline="\n")
        proc = subprocess.run(
            [self.lua_bin, str(d_p), str(ROOT), str(in_p), str(out_p), mode],
            capture_output=True, text=True,
        )
        self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)
        return out_p.read_text(encoding="ascii").splitlines()

    def test_scrypt_lua_sync_and_sliced_match_hashlib_matrix(self):
        cases = [
            (b"", b"", 16, 1, 1, 32),
            (b"pass\x00word", b"salt\xff\x80", 64, 2, 3, 40),
            (b"has\xc5\x82o \xc4\x85\xc4\x99", b"utf8-salt", 128, 4, 2, 32),
            (b"A" * 120, b"B" * 120, 256, 8, 1, 64),  # pass and salt longer than 64 bytes -> HMAC key hashing path
            (bytes(range(256)), b"zero-salt", 64, 3, 2, 17),
        ]
        rows = ["%s|%s|%d|%d|%d|%d" % (pw.hex(), salt.hex(), n, r, p, dk) for pw, salt, n, r, p, dk in cases]
        with tempfile.TemporaryDirectory() as tmp:
            out_lines = self.run_lua(tmp, "matrix", rows)
        self.assertEqual(len(out_lines), len(cases))
        for (pw, salt, n, r, p, dk), got in zip(cases, out_lines):
            expected = hashlib.scrypt(pw, salt=salt, n=n, r=r, p=p, dklen=dk).hex()
            self.assertEqual(got, expected, "scrypt_lua mismatch N=%d r=%d p=%d" % (n, r, p))

    def test_scrypt_lua_production_fallback_b_matches_reference_within_slice_budget(self):
        pw = b"vector-passphrase"
        salt = b"arksylab-js:v1-scrypt-salt"
        rows = ["%s|%s|%d|%d|%d|%d" % (pw.hex(), salt.hex(), 32768, 8, 1, 32)]
        with tempfile.TemporaryDirectory() as tmp:
            out_lines = self.run_lua(tmp, "prod", rows)
        self.assertEqual(len(out_lines), 1)
        parts = out_lines[0].split("|")
        self.assertEqual(len(parts), 5)
        got_hex, max_rm, max_pb, total_rm, slices = parts[0], int(parts[1]), int(parts[2]), int(parts[3]), int(parts[4])
        expected_hex = hashlib.scrypt(
            pw, salt=salt, n=32768, r=8, p=1, dklen=32, maxmem=256 * 1024 * 1024
        ).hex()
        self.assertEqual(got_hex, expected_hex, "production fallback B key mismatch")
        self.assertLessEqual(max_rm, 20, "ROMix per-slice budget exceeded")
        self.assertLessEqual(max_pb, 8, "PBKDF2 per-slice budget exceeded")
        self.assertEqual(total_rm, 2 * 32768, "total ROMix iterations accounted exactly")
        self.assertGreater(slices, 1000, "computed in many small timer slices, not one blocking chunk")
        print("Fallback B production N=32768: slices=%d, maxRomixPerSlice=%d, maxPbPerSlice=%d" % (slices, max_rm, max_pb))


if __name__ == "__main__":
    unittest.main()
