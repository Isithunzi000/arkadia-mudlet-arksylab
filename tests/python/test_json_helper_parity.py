import json
import random
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))

import run_lua_tests  # noqa: E402

DRIVER = r"""
package.path = arg[1] .. '/tests/lua/?.lua;' .. package.path
local json = require('json_helper')
local inp = assert(io.open(arg[2], 'rb'))
local outp = assert(io.open(arg[3], 'wb'))
for line in inp:lines() do
  line = line:gsub('\r$', '')
  local raw = line:gsub('%x%x', function(cc) return string.char(tonumber(cc, 16)) end)
  local val, err = json.decode(raw)
  if val == nil then
    outp:write('ERR\n')
  else
    local enc = json.encode(val)
    outp:write((enc:gsub('.', function(c) return string.format('%02x', string.byte(c)) end)), '\n')
  end
end
inp:close()
outp:close()
"""


def gen_value(rng, depth=0):
    choices = ["int", "float", "str", "bool", "null"]
    if depth < 4:
        choices += ["arr", "obj"]
    kind = rng.choice(choices)
    if kind == "int":
        return rng.randint(-10**12, 10**12)
    if kind == "float":
        return rng.choice([0.5, -1.25, 100.75, -0.125, 2048.5])
    if kind == "str":
        alphabet = list("abcXYZ019 _-#/\"\\") + [
            "\n", "\t", "\b", "\r", "\u0105", "\u017c", "\u0119",
            "\U0001f642", "\u00e9", "\x00", "\x1f",
        ]
        return "".join(rng.choice(alphabet) for _ in range(rng.randint(0, 20)))
    if kind == "bool":
        return rng.choice([True, False])
    if kind == "null":
        return None
    if kind == "arr":
        return [gen_value(rng, depth + 1) for _ in range(rng.randint(1, 6))]
    return {f"k{i}_{rng.randint(0, 99)}": gen_value(rng, depth + 1) for i in range(rng.randint(1, 6))}


class JsonHelperParityTests(unittest.TestCase):
    def test_lua_decode_matches_python_json_loads(self):
        rng = random.Random(20261223)
        inputs = []
        expected = []

        for name in ("dialects.json", "golden.json"):
            raw = (ROOT / "tests" / "vectors" / name).read_bytes()
            inputs.append(raw)
            expected.append(json.loads(raw.decode("utf-8")))

        for _ in range(300):
            obj = gen_value(rng)
            raw = json.dumps(obj, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
            inputs.append(raw)
            expected.append(obj)

        for _ in range(100):
            obj = {"data": [gen_value(rng) for _ in range(4)], "ok": True}
            raw = json.dumps(obj, ensure_ascii=True).encode("utf-8")
            inputs.append(raw)
            expected.append(obj)

        invalid = [
            b'{"a":1,}', b'[1,]', b'01', b'"\\uD800"', b'"\\uDC00"', b'NaN', b'1.', b'true false',
            b'"unterminated', b'{"a" 1}', b'[1 2]',
        ]

        lua_bin = run_lua_tests.find_lua_bin(ROOT)
        with tempfile.TemporaryDirectory() as td:
            in_p = Path(td) / "in.hex"
            out_p = Path(td) / "out.hex"
            script_p = Path(td) / "driver.lua"
            lines = [raw.hex() for raw in inputs] + [x.hex() for x in invalid]
            in_p.write_text("\n".join(lines) + "\n", encoding="ascii", newline="\n")
            script_p.write_text(DRIVER, encoding="ascii", newline="\n")
            proc = subprocess.run(
                [lua_bin, str(script_p), str(ROOT), str(in_p), str(out_p)],
                cwd=str(ROOT), capture_output=True, text=True,
            )
            self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)
            out_lines = out_p.read_text(encoding="ascii").splitlines()

        self.assertEqual(len(out_lines), len(inputs) + len(invalid))
        for i, (exp, enc_hex) in enumerate(zip(expected, out_lines)):
            self.assertNotEqual(enc_hex, "ERR", f"valid JSON rejected at index {i}")
            got = json.loads(bytes.fromhex(enc_hex).decode("utf-8"))
            self.assertEqual(got, exp, f"JSON mismatch at index {i}")
        for enc_hex in out_lines[len(inputs):]:
            self.assertEqual(enc_hex, "ERR", "invalid JSON was accepted")


if __name__ == "__main__":
    unittest.main()
