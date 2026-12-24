import sys
import unittest
from pathlib import Path

NATIVE_DIR = Path(__file__).resolve().parents[2] / "tests" / "native"
sys.path.insert(0, str(NATIVE_DIR))

import fake_arkadia  # noqa: E402

IAC, SB, SE, GMCP = 255, 250, 240, 201


class FakeServerTelnetParserTests(unittest.TestCase):
    def test_real_gmcp_subnegotiation_frame_extracts_package_bytes(self):
        frame = bytes((IAC, SB, GMCP)) + b"char.info {}" + bytes((IAC, SE))
        plain, gmcp, tail = fake_arkadia.parse_telnet_stream(frame)
        self.assertEqual(plain, b"")
        self.assertEqual(gmcp, [b"char.info {}"], "parser must extract GMCP subneg payload after option byte")
        self.assertEqual(tail, b"")

    def test_partial_frame_waits_for_iac_se_and_ignores_non_gmcp_sb(self):
        partial = bytes((IAC, SB, GMCP)) + b"char.info {\"x\":"
        _, gmcp, tail = fake_arkadia.parse_telnet_stream(partial)
        self.assertEqual(gmcp, [])
        self.assertEqual(tail, partial)
        non_gmcp = bytes((IAC, SB, 24)) + b"term" + bytes((IAC, SE))
        _, gmcp2, _ = fake_arkadia.parse_telnet_stream(non_gmcp)
        self.assertEqual(gmcp2, [])


if __name__ == "__main__":
    unittest.main()
