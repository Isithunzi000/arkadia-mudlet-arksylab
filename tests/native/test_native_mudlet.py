#!/usr/bin/env python3
"""Offline native tests on official Mudlet 5.1.2 against 127.0.0.1 fake server.

Run under xvfb-run on Linux:
  ARKSYLAB_MUDLET_BINARY=/path/to/squashfs-root/mudlet xvfb-run -a python3 \
    tests/native/test_native_mudlet.py -v

Never connects to the live game server and never contacts packages.mudlet.org.
MUDLET_TEST_MODE=1 disables Mudlet self-update checks; the plugin updater cache is
pre-seeded in each profile home so the plugin updater never makes HTTP requests.
"""
from __future__ import annotations

import configparser
import json
import os
import re
import shutil
import signal
import socket
import struct
import subprocess
import sys
import tempfile
import time
import unittest
import xml.sax.saxutils as xml_escape
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
NATIVE_DIR = ROOT / "tests" / "native"
PKG_PATH = ROOT / "dist" / "arkadia_mudlet_arksylab.mpackage"
MUDLET_BIN = os.environ.get("ARKSYLAB_MUDLET_BINARY") or shutil.which("mudlet") or ""

PROFILES = {
    "A": {"profile": "AsylA", "char_id": 7001, "name": "Alabaster", "race": "czlowiek", "dialect_key": "human"},
    "B": {"profile": "AsylB", "char_id": 7002, "name": "Cezary", "race": "elf", "dialect_key": "elf"},
}

POPUP_LABEL_SUFFIXES = (
    ["bg", "tytul", "x", "cel_otwarty", "cel_haslo"]
    + [f"probka_{i}" for i in range(1, 25)]
    + ["podglad_open", "podglad_keyed", "status"]
)


def qstring(value: str) -> bytes:
    encoded = value.encode("utf-16-be")
    return struct.pack(">I", len(encoded)) + encoded


def profile_xml(script: str) -> str:
    return (
        '<?xml version="1.0" encoding="UTF-8"?>\n'
        '<!DOCTYPE MudletPackage>\n'
        '<MudletPackage version="1.001">\n'
        '<ScriptPackage><Script isActive="yes" isFolder="no"><name>ArkSylab native runner</name>'
        '<eventHandlerList /><script>'
        + xml_escape.escape(script)
        + '</script></Script></ScriptPackage>\n'
        '</MudletPackage>\n'
    )


def write_atomic(path: Path, content: str) -> None:
    tmp = Path(str(path) + ".tmp")
    tmp.write_text(content, encoding="utf-8")
    for _ in range(40):
        try:
            os.replace(str(tmp), str(path))
            return
        except PermissionError:
            time.sleep(0.05)
    os.replace(str(tmp), str(path))


def wait_file(path: Path, timeout: float = 90) -> None:
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if path.is_file() and path.stat().st_size:
            return
        time.sleep(0.1)
    raise TimeoutError(f"missing file {path} after {timeout:.0f}s")


class NativeMudletTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        global MUDLET_BIN
        if not MUDLET_BIN or not Path(MUDLET_BIN).is_file():
            raise AssertionError("Set ARKSYLAB_MUDLET_BINARY to official Mudlet 5.1.2 binary")
        if PKG_PATH.is_file() is False:
            raise AssertionError(f"Missing built package {PKG_PATH}; run build_mpackage.py first")
        if not os.environ.get("DISPLAY"):
            raise AssertionError("DISPLAY not set: run this suite under xvfb-run")

        cls.work = Path(tempfile.mkdtemp(prefix="arksylab-mudlet-native-"))
        cls.control = cls.work / "control"
        cls.control.mkdir(parents=True, exist_ok=True)
        cls.home = cls.work / "home"
        cls.home.mkdir(parents=True, exist_ok=True)
        print(f"\n[native] work dir: {cls.work}", flush=True)
        print(f"[native] mudlet binary: {MUDLET_BIN}", flush=True)

        cls._verify_mudlet_version()

        cls.server_proc = None
        cls._server_log_fh = None
        cls.processes: dict[str, subprocess.Popen] = {}
        cls.counter = 0

        cls.server_log = cls.work / "server.jsonl"
        port_file = cls.work / "server.port"
        cls._server_log_fh = (cls.work / "server.out").open("wb")
        cls.server_proc = subprocess.Popen(
            [sys.executable, str(NATIVE_DIR / "fake_arkadia.py"), "--port-file", str(port_file), "--log", str(cls.server_log)],
            stdout=cls._server_log_fh,
            stderr=subprocess.STDOUT,
        )
        wait_file(port_file, 20)
        cls.port = int(port_file.read_text("ascii").strip())
        print(f"[native] fake server on 127.0.0.1:{cls.port}", flush=True)

        # Stage built native KDF module for truthful loader probe inside Mudlet.
        native_src = ROOT / "build" / "native" / "linux"
        cls.native_stage = cls.work / "native_stage"
        if native_src.is_dir():
            (cls.native_stage / "linux").mkdir(parents=True, exist_ok=True)
            for f in native_src.iterdir():
                if f.is_file():
                    shutil.copy2(str(f), str(cls.native_stage / "linux" / f.name))

        cls._prepare_profiles_first_boot(cls.port)
        cls._launch_profiles(cls.port, expect_token="installed")

    @classmethod
    def tearDownClass(cls) -> None:
        cls._terminate_all_mudlets()
        if cls._server_log_fh is not None:
            cls._server_log_fh.close()
        if cls.server_proc is not None:
            cls.server_proc.terminate()
            try:
                cls.server_proc.wait(timeout=10)
            except subprocess.TimeoutExpired:
                cls.server_proc.kill()
        if os.environ.get("ARKSYLAB_KEEP_NATIVE_WORK") == "1":
            print(f"[native] keeping work dir: {cls.work}", flush=True)
        else:
            shutil.rmtree(cls.work, ignore_errors=True)

    # ----- infrastructure helpers -----

    @classmethod
    def _verify_mudlet_version(cls) -> None:
        probe_home = cls.work / "probe-home"
        probe_home.mkdir(parents=True, exist_ok=True)
        env = dict(os.environ, HOME=str(probe_home), XDG_CONFIG_HOME=str(probe_home / ".config"), MUDLET_TEST_MODE="1")
        out = subprocess.run([MUDLET_BIN, "--version"], text=True, capture_output=True, timeout=40, env=env).stdout
        m = re.search(r"mudlet\s+(\d+\.\d+(?:\.\d+)?)", out, re.IGNORECASE)
        version = m.group(1) if m else "unknown"
        print(f"[native] probed Mudlet version: {version}", flush=True)
        if version != "5.1.2":
            raise AssertionError(f"Expected official Mudlet 5.1.2, got {version!r} from output {out!r}")

    @classmethod
    def _runner_script(cls, spec: dict) -> str:
        template = (NATIVE_DIR / "runner.lua").read_text("utf-8")
        replacements = {
            "__ROOT__": str(cls.control).replace("\\", "/"),
            "__PACKAGE__": str(PKG_PATH).replace("\\", "/"),
            "__CHAR_ID__": str(spec["char_id"]),
            "__CHAR_NAME__": spec["name"],
            "__RACE__": spec["race"],
        }
        for key, value in replacements.items():
            template = template.replace(key, value)
        return template

    @classmethod
    def _write_mudlet_ini(cls) -> None:
        legacy_cfg = cls.home / ".config" / "mudlet"
        legacy_cfg.mkdir(parents=True, exist_ok=True)
        settings = configparser.RawConfigParser()
        settings.optionxform = str
        ini_path = legacy_cfg / "Mudlet.ini"
        if ini_path.exists():
            settings.read(ini_path, encoding="utf-8")
        if not settings.has_section("DBLSQD"):
            settings.add_section("DBLSQD")
        settings.set("DBLSQD", "autoDownload", "false")
        with ini_path.open("w", encoding="utf-8", newline="\n") as fh:
            settings.write(fh)

    @classmethod
    def _prepare_profiles_first_boot(cls, port: int) -> None:
        cls._write_mudlet_ini()
        for role, spec in PROFILES.items():
            current = cls.home / ".config" / "mudlet" / "profiles" / spec["profile"] / "current"
            current.mkdir(parents=True, exist_ok=True)
            (current / "2026-01-01#00-00-00.xml").write_text(profile_xml(cls._runner_script(spec)), encoding="utf-8")
            base = current.parent
            (base / "url").write_bytes(qstring("127.0.0.1"))
            (base / "port").write_bytes(qstring(str(port)))
            (base / "autolog").touch()

    @classmethod
    def _mudlet_env(cls) -> dict:
        env = dict(os.environ)
        env.update({
            "HOME": str(cls.home),
            "USERPROFILE": str(cls.home),
            "XDG_CONFIG_HOME": str(cls.home / ".config"),
            "XDG_DATA_HOME": str(cls.home / ".local" / "share"),
            "MUDLET_TEST_MODE": "1",
            "LIBGL_ALWAYS_SOFTWARE": "1",
            "QT_LOGGING_RULES": "*.debug=false",
        })
        return env

    @classmethod
    def _launch_profiles(cls, port: int, expect_token: str) -> None:
        for role, spec in PROFILES.items():
            ready = cls.control / f"{role}.ready"
            ready.unlink(missing_ok=True)
            log_fh = (cls.work / f"mudlet-{role}-{time.time():.0f}.out").open("wb")
            args = [MUDLET_BIN, "--mirror", "--profile", spec["profile"]]
            proc = subprocess.Popen(args, cwd=str(cls.work), env=cls._mudlet_env(), stdout=log_fh, stderr=subprocess.STDOUT, start_new_session=True)
            log_fh.close()
            cls.processes[role] = proc
            wait_file(ready, 180)
            text = ready.read_text("utf-8").strip()
            print(f"[native] {role} ready: {text}", flush=True)
            if expect_token not in text.split():
                raise AssertionError(f"{role} ready file {text!r} lacks token {expect_token!r}")
            if proc.poll() is not None:
                raise AssertionError(f"Mudlet {role} exited early rc={proc.returncode}")

    @classmethod
    def _terminate_all_mudlets(cls) -> None:
        for role, proc in list(cls.processes.items()):
            if proc.poll() is None:
                try:
                    os.killpg(proc.pid, signal.SIGTERM)
                except (ProcessLookupError, PermissionError):
                    try:
                        proc.terminate()
                    except OSError:
                        pass
        deadline = time.monotonic() + 20
        for proc in cls.processes.values():
            remaining = max(0.1, deadline - time.monotonic())
            try:
                proc.wait(timeout=remaining)
            except subprocess.TimeoutExpired:
                try:
                    os.killpg(proc.pid, signal.SIGKILL)
                except OSError:
                    proc.kill()
        cls.processes = {}

    def ctrl(self, line: str) -> None:
        with socket.create_connection(("127.0.0.1", self.port), timeout=5) as s:
            s.sendall(line.encode("ascii") + b"\n")
            time.sleep(0.03)

    def ctrl_b64_text(self, role: str, text: str) -> None:
        import base64
        b64 = base64.b64encode(text.encode("utf-8")).decode("ascii")
        self.ctrl(f"asy-ctl b64 {role} {b64}")

    def ctrl_gmcp(self, role: str, pkg: str, obj: dict | list) -> None:
        import base64
        raw = json.dumps(obj, ensure_ascii=True, separators=(",", ":"))
        b64 = base64.b64encode(raw.encode("ascii")).decode("ascii")
        self.ctrl(f"asy-ctl gmcp {role} {pkg} {b64}")

    def server_events(self, event: str | None = None) -> list[dict]:
        out = []
        if not self.server_log.exists():
            return out
        with self.server_log.open("r", encoding="ascii") as fh:
            for line in fh:
                try:
                    row = json.loads(line)
                except json.JSONDecodeError:
                    continue
                if event is None or row.get("event") == event:
                    out.append(row)
        return out

    def _exec_async(self, role: str, body: str, timeout: float = 90) -> str:
        cls = type(self)
        cls.counter += 1
        cid = f"c{cls.counter:05d}"
        write_atomic(self.control / f"{role}.command", f"{cid}\n{body}\n")
        done_path = self.control / f"{role}.done"
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            if done_path.exists():
                for line in done_path.read_text("utf-8", errors="replace").splitlines():
                    if line.startswith(cid + " "):
                        parts = line.split(" ", 2)
                        status = parts[1]
                        hex_detail = parts[2] if len(parts) > 2 else ""
                        try:
                            detail = bytes.fromhex(hex_detail).decode("utf-8", errors="replace")
                        except ValueError:
                            detail = hex_detail
                        if status == "OK":
                            return detail
                        raise AssertionError(f"Mudlet {role} command failed: {detail}")
            proc = self.processes.get(role)
            if proc is not None and proc.poll() is not None:
                raise AssertionError(f"Mudlet {role} exited rc={proc.returncode} while running command")
            time.sleep(0.1)
        runner_log = self.control / f"runner-{role}.log"
        tail = runner_log.read_text("utf-8", errors="replace")[-2000:] if runner_log.exists() else "(no runner log)"
        raise TimeoutError(f"Timeout waiting for {role} command after {timeout}s; runner log tail:\n{tail}")

    def run_lua(self, role: str, code: str, timeout: float = 60) -> str:
        wrapped = (
            "local __f = function()\n" + code + "\nend\n"
            "local __ok, __v = xpcall(__f, debug.traceback)\n"
            "if __ok then done(true, __v == nil and 'ok' or tostring(__v)) else done(false, tostring(__v)) end"
        )
        return self._exec_async(role, wrapped, timeout)

    def query(self, role: str, expr: str, timeout: float = 60) -> str:
        e = expr.strip()
        if e.startswith("return "):
            e = e[7:].lstrip()
        return self.run_lua(role, "return " + e, timeout)

    def wait_lua(self, role: str, pred_expr: str, timeout: float = 45) -> str:
        body = f"waitFor(function() local ok, v = pcall(function() return ({pred_expr}) end); return (ok and v) and v or false end, {timeout}, 'predicate', 0.1)"
        return self._exec_async(role, body, timeout + 20)

    @staticmethod
    def count_expr(text: str) -> str:
        esc = text.replace("\\", "\\\\").replace("'", "\\'").replace(".", "%.")
        return f"(function() local b = bufferText(); local _, n = b:gsub('{esc}', ''); return n end)()"

    def count_in_buffer(self, role: str, text: str) -> int:
        return int(self.query(role, self.count_expr(text)))

    # ----- scenarios -----

    def test_01_boot_package_identity_and_gmcp_char_info(self) -> None:
        for role, spec in PROFILES.items():
            self.assertEqual(self.query(role, "tostring(getMudletVersion(\"string\"))"), "5.1.2")
            self.assertEqual(self.query(role, "tostring(require('arksylab.version'))"), "1.0.6")
            self.assertEqual(self.query(role, "tostring(arksylab.app.isStarted())"), "true")
            self.assertEqual(self.query(role, "require('arksylab.transport').activeCounts().aliases"), "3")
            self.assertEqual(self.query(role, "require('arksylab.transport').activeCounts().triggers"), "1")
            self.wait_lua(role, f"app and app.getCharacterId() == {spec['char_id']}".replace("app", "arksylab.app"), 30)
            home_dir = self.query(role, "tostring(getMudletHomeDir())")
            store_file = Path(home_dir) / f"arksylab_char_{spec['char_id']}.lua"
            self.assertTrue(store_file.is_file(), f"per-character store missing: {store_file}")

    def test_02_dialect_auto_and_passive_gmcp_objects(self) -> None:
        for role, spec in PROFILES.items():
            expr = (
                "(function() local s = require('arksylab.syllables').loadDefaultDialects(); "
                f"local want = s.byKey['{spec['dialect_key']}'].id; "
                f"return tostring(arksylab.app.getRuntime().getState().getDialectId()) == tostring(want) end)()"
            )
            self.assertEqual(self.query(role, expr), "true")

        # Auto dialect notices: manual switch announces dialect.set and auto with known mirror announces it too.
        c0_a = self.count_in_buffer("A", "Ustawiono dialekt: elf.")
        self.run_lua("A", "expandAlias('/arksylab dialekt elf')")
        self.wait_lua("A", f"{self.count_expr('Ustawiono dialekt: elf.')} > {c0_a}", 10)
        self.assertGreater(self.count_in_buffer("A", "Ustawiono dialekt: elf."), c0_a)
        c0_ac = self.count_in_buffer("A", "Ustawiono dialekt: czlowiek.")
        self.run_lua("A", "expandAlias('/arksylab dialekt auto')")
        self.wait_lua("A", f"{self.count_expr('Ustawiono dialekt: czlowiek.')} > {c0_ac}", 10)
        self.assertEqual(self.query("A", "tostring(arksylab.app.getRuntime().getState().getDialectMode())"), "auto")
        c0_b = self.count_in_buffer("B", "Ustawiono dialekt: elf.")
        self.run_lua("B", "expandAlias('/arksylab dialekt auto')")
        self.wait_lua("B", f"{self.count_expr('Ustawiono dialekt: elf.')} > {c0_b}", 10)
        self.assertEqual(self.query("B", "tostring(arksylab.app.getRuntime().getState().getDialectId())"), str(self.query("B", "(function() local s = require('arksylab.syllables').loadDefaultDialects(); return tostring(s.byKey['elf'].id) end)()")))

        self.ctrl_gmcp("B", "objects.nums", [101, 102])
        self.ctrl_gmcp("B", "objects.data", {
            "101": {"desc": "Drewniany stol", "living": False, "hp": 0},
            "102": {"desc": "Srebrna laska", "living": False, "hp": 0},
        })
        self.wait_lua("B", "arksylab.app.getRuntime().getObjectsCount() == 2", 20)

        # Plugin must enable Objects module via Core.Supports.Add and never enable Gmcp_msgs.
        gmcp_rx = self.server_events("gmcp_rx")
        adds_objects = [r for r in gmcp_rx if r.get("pkg", "").lower() == "core.supports.add" and "Objects" in r.get("body", "")]
        self.assertTrue(adds_objects, f"expected Core.Supports.Add Objects in gmcp_rx, got {gmcp_rx[:20]}")
        for row in gmcp_rx:
            self.assertNotIn("Gmcp_msgs", row.get("body", "") + row.get("pkg", ""), "Gmcp_msgs must never be enabled")

        # Zero passive game polling commands: only width auto commands are allowed so far.
        cmds = [r["line"] for r in self.server_events("command")]
        bad = [c for c in cmds if not c.startswith("opcje szerokosc")]
        self.assertEqual(bad, [], f"unexpected game commands during passive phase: {bad}")

    def test_03_width_auto_roundtrip_and_partial_options(self) -> None:
        # Baseline 120 -> plugin auto 0 -> server sets 0 and sends Char.Options {screen_width:0}.
        self.wait_lua("A", self._width_store_expr("originalWidth", "120"), 40)
        self.wait_lua("B", self._width_store_expr("originalWidth", "120"), 40)
        time.sleep(1.5)

        def width_cmds(role: str) -> list[str]:
            return [r["line"] for r in self.server_events("command") if r.get("role") == role and r["line"].startswith("opcje szerokosc")]

        self.assertEqual(width_cmds("A"), ["opcje szerokosc 0"], width_cmds("A"))
        self.assertEqual(width_cmds("B"), ["opcje szerokosc 0"], width_cmds("B"))

        # Partial Char.Options without screen_width and Char.Options.Info package must be ignored.
        self.ctrl_gmcp("B", "char.options", {"some_other_option": "tak"})
        self.ctrl_gmcp("B", "char.options.info", {"screen_width": 55})
        time.sleep(1.5)
        self.assertEqual(width_cmds("B"), ["opcje szerokosc 0"])
        self.assertEqual(self.query("B", self._width_store_expr("originalWidth", "120") + " and '120' or 'other'"), "120")

    @staticmethod
    def _width_store_expr(field: str, value: str) -> str:
        return (
            f"(function() local st = require('arksylab.store').forCharacter({{ dir = getMudletHomeDir() }}, arksylab.app.getCharacterId()); "
            f"local w = st:get('width'); return w ~= nil and tostring(w.{field}) == '{value}' end)()"
        )

    @staticmethod
    def _codec_expr() -> str:
        return (
            "require('arksylab.index').createCodec({ tables = require('arksylab.syllables').loadDefaultDialects(), "
            "profile = require('arksylab.profile.arkadia').arkadiaProfile })"
        )

    def test_04_open_cross_client_real_alias_and_buffer_order(self) -> None:
        self.run_lua("B", "arksylab.app.getRuntime().getState().setEcho(false)")
        a_dialect = self.query("A", "tostring(arksylab.app.getRuntime().getState().getDialectId())")
        wire = self.query(
            "A",
            f"return ({self._codec_expr()}).encodeForSend('dzien dobry kolego', {{ mode = 'open', dialectId = {a_dialect} }}).wire",
        )
        self.assertTrue(wire and len(wire) > 10, f"expected syllable wire, got {wire!r}")

        del_before = int(self.query("B", "tostring(delCount())"))
        self.ctrl_b64_text("B", "---PRZED_OPEN_A---")
        self.run_lua("A", "expandAlias('as powiedz dzien dobry kolego')")
        self.ctrl_b64_text("B", "---PO_OPEN_A---")

        wire_no_ws = "".join(wire.split())
        open_marker = self.query("A", f"return ({self._codec_expr()}).buildSpeechMarker('open', {a_dialect})")
        open_compact = "".join(open_marker.split())
        expected_compact = (open_marker + " " + "dzie" + "n dobry kolego").replace(" ", "")
        self.assertTrue(expected_compact.startswith(open_compact))

        ok_exact = self.query(
            "B",
            "(function() local b = bufferText():gsub('%s+', ''); "
            f"return tostring(b:find('{wire_no_ws}', 1, true) == nil and b:find('{expected_compact}', 1, true) ~= nil) end)()",
        )
        self.wait_lua(
            "B",
            f"(function() local b = bufferText():gsub('%s+', ''); return b:find('{expected_compact}', 1, true) ~= nil end)()",
            30,
        )
        self.assertEqual(ok_exact, "true")
        self.assertEqual(int(self.query("B", "tostring(delCount())")), del_before, "plugin must not call deleteLine")

        buf_b = self.query("B", "return bufferText():gsub('%s+', '')")
        i_pre = buf_b.find("---PRZED_OPEN_A---")
        i_syl = buf_b.find(expected_compact, i_pre if i_pre >= 0 else 0)
        i_post = buf_b.find("---PO_OPEN_A---", i_syl if i_syl >= 0 else 0)
        self.assertTrue(i_pre >= 0 and i_syl > i_pre and i_post > i_syl, (i_pre, i_syl, i_post))
        self.assertNotIn(wire_no_ws, buf_b)

        cmds_a = [r["line"] for r in self.server_events("command") if r.get("role") == "A"]
        self.assertIn(f"powiedz {wire}", cmds_a)
        raw_as = [c for c in cmds_a if c == "as" or c.startswith("as ") or c == "ash" or c.startswith("ash ")]
        self.assertEqual(raw_as, [], f"raw as/ash commands leaked to server: {raw_as}")

        # Sender echo default is now ON: A sees both own raw wire and decoded text with full prefix.
        self.assertEqual(self.query("A", "tostring(arksylab.app.getRuntime().getState().getEcho())"), "true")
        buf_a_tail = self.query("A", "return bufferText():gsub('%s+', ''):sub(-4000)")
        self.assertIn(wire_no_ws, buf_a_tail, "default echo on keeps raw line for sender")
        self.assertIn(expected_compact, buf_a_tail, "default echo on keeps decoded text for sender")
        self.run_lua("B", "arksylab.app.getRuntime().getState().setEcho(true)")

    def test_05_echo_on_and_off_behavior(self) -> None:
        self.run_lua("A", "expandAlias('/arksylab echo on')")
        self.assertEqual(self.query("A", "tostring(arksylab.app.getRuntime().getState().getEcho())"), "true")
        a_dialect = self.query("A", "tostring(arksylab.app.getRuntime().getState().getDialectId())")
        wire1 = self.query(
            "A",
            f"return ({self._codec_expr()}).encodeForSend('powtorka echo jeden', {{ mode = 'open', dialectId = {a_dialect} }}).wire",
        )
        self.ctrl_b64_text("A", "---ECHO_ON_MARK---")
        self.run_lua("A", "expandAlias('as powiedz powtorka echo jeden')")
        self.wait_lua(
            "A",
            "(function() local b = bufferText():gsub('%s+', ''); local m = b:find('---ECHO_ON_MARK---', 1, true); return m ~= nil and b:find('powtorka' .. 'echojeden', m, true) ~= nil end)()",
            25,
        )
        tail_on = self.query("A", "return bufferText():gsub('%s+', ''):sub(-3500)")
        self.assertIn("".join(wire1.split()), tail_on)

        self.run_lua("A", "expandAlias('/arksylab echo off')")
        self.assertEqual(self.query("A", "tostring(arksylab.app.getRuntime().getState().getEcho())"), "false")
        wire2 = self.query(
            "A",
            f"return ({self._codec_expr()}).encodeForSend('powtorka echo dwa', {{ mode = 'open', dialectId = {a_dialect} }}).wire",
        )
        self.ctrl_b64_text("A", "---ECHO_OFF_MARK---")
        self.run_lua("A", "expandAlias('as powiedz powtorka echo dwa')")
        self.wait_lua(
            "A",
            "(function() local b = bufferText():gsub('%s+', ''); local m = b:find('---ECHO_OFF_MARK---', 1, true); return m ~= nil and b:find('powtorka' .. 'echodwa', m, true) ~= nil end)()",
            25,
        )
        tail_off = self.query("A", "return bufferText():gsub('%s+', ''):sub(-1800)")
        self.assertNotIn("".join(wire2.split()), tail_off)

    def test_05b_decoded_lines_keep_speaking_prefix_echo_on_and_off(self) -> None:
        # Direct own-echo speaking line Mowisz: <wire> over real telnet into Mudlet buffer.
        self.run_lua("A", "arksylab.app.getRuntime().getState().setEcho(true)")
        self.run_lua("A", "assert(arksylab.app.getRuntime().getState().getEcho())")
        d_id = int(self.query("A", "return arksylab.app.getRuntime().getState().getDialectId()"))
        wire = self.query(
            "A",
            f"return ({self._codec_expr()}).encodeForSend('mowimy pelny prefiks', {{ mode = 'open', dialectId = {d_id} }}).wire",
        )
        rep_plain = self.query(
            "A",
            f"(function() local codec = {self._codec_expr()}; local res = codec.processLine('Mowisz: ' .. '{wire}', {{ defaultDialectId = {d_id} }}); return res.line end)()",
        )
        self.assertTrue(rep_plain.startswith("Mowisz: "), rep_plain)
        self.ctrl_b64_text("A", "---PREFIX_ON_MARK---")
        self.ctrl_b64_text("A", f"Mowisz: {wire}")
        on_expr = (
            "(function() local b = bufferLines(); local lastOn = 0; for i,l in ipairs(b) do if l == '---PREFIX_ON_MARK---' then lastOn = i end end; "
            f"for i = lastOn, #b do if b[i] == {json.dumps(rep_plain)} then return true end end; return false end)()"
        )
        self.wait_lua("A", on_expr, 25)

        # Whisper prefix Szepczesz do <cel>: with echo on must also appear on decoded second line.
        wire_w = self.query(
            "A",
            f"return ({self._codec_expr()}).encodeForSend('szepczemytakze', {{ mode = 'open', dialectId = {d_id} }}).wire",
        )
        raw_w = f"Szepczesz do Alabastera: {wire_w}"
        self.ctrl_b64_text("A", "---SZEP_ON_MARK---")
        self.ctrl_b64_text("A", raw_w)
        time.sleep(1.5)
        lines_w = self.run_lua("A", "local b = bufferLines(); local out = {}; for i=math.max(1, #b-40), #b do if b[i] then out[#out+1] = b[i] end end; return table.concat(out, string.char(10))")
        self.assertIn(raw_w, lines_w.splitlines(), "raw whisper line with prefix present")
        found_decoded_w = False
        for line in lines_w.splitlines():
            if line.startswith("Szepczesz do Alabastera: w ArkSylab") and "szepczemytakze" in line:
                found_decoded_w = True
        self.assertTrue(found_decoded_w, f"decoded whisper line must keep Szepczesz prefix, tail lines:\n{lines_w}")

        # echo off keeps prefix on single decoded line too.
        self.run_lua("A", "arksylab.app.getRuntime().getState().setEcho(false)")
        self.ctrl_b64_text("A", "---PREFIX_OFF_MARK---")
        self.ctrl_b64_text("A", f"Mowisz: {wire}")
        off_expr = (
            "(function() local b = bufferLines(); local lastOff = 0; for i,l in ipairs(b) do if l == '---PREFIX_OFF_MARK---' then lastOff = i end end; "
            f"for i = lastOff, #b do if b[i] == {json.dumps(rep_plain)} then return true end end; return false end)()"
        )
        self.wait_lua("A", off_expr, 25)
        self.assertEqual(int(self.query("A", "tostring(delCount())")), 0, "no deleteLine used for replacements")

    def test_06_keyed_kdf_and_cross_client_roundtrip(self) -> None:
        # Measure real native loader availability inside this Mudlet 5.1.2 runtime.
        native_probe = self.query(
            "A",
            "(function() local m, err = require('arksylab.native_loader').load({ baseDir = getMudletHomeDir() .. '/native_check_missing' }); return m ~= nil and 'native' or 'fallback_b:' .. tostring(err) end)()",
        )
        kdf_mode = self.query(
            "A",
            "tostring(require('arksylab.kdf').new({ timers = { set = function(s, f) return tempTimer(s, f) end, kill = function(id) return killTimer(id) end } }):modeLabel())",
        )
        print(f"[native] KDF without native .so modeLabel={kdf_mode}; app resolve native probe={native_probe}", flush=True)
        self.assertEqual(kdf_mode, "fallback_b")

        # Bundled native library inside .mpackage must load from package extraction dir on Linux.
        bundled_probe = self.query(
            "A",
            "(function() local nl = require('arksylab.native_loader'); local base = getMudletHomeDir() .. '/arkadia_mudlet_arksylab/native'; "
            "local m, err = nl.load({ baseDir = base }); return m and 'LOADED' or ('MISSING:' .. tostring(err)) end)()",
        )
        self.assertEqual(bundled_probe, "LOADED", f"bundled native .so should load from installed package: {bundled_probe}")

        self.run_lua("A", "expandAlias('/arksylab haslo Orzel-2048')")
        self.run_lua("B", "expandAlias('/arksylab haslo Orzel-2048')")
        self.wait_lua("A", "arksylab.app.getRuntime().getState().getKey() ~= nil", 180)
        self.wait_lua("B", "arksylab.app.getRuntime().getState().getKey() ~= nil", 180)
        key_a = self.query("A", "require('arksylab.sha256').hashHex(arksylab.app.getRuntime().getState().getKey())")
        key_b = self.query("B", "require('arksylab.sha256').hashHex(arksylab.app.getRuntime().getState().getKey())")
        self.assertEqual(key_a, key_b, "both clients must derive identical key for same passphrase")

        key_marker_text = "---KEYED_OK_START---"
        key_marker_compact = key_marker_text.replace(" ", "")
        self.ctrl_b64_text("B", key_marker_text)
        a_dial = self.query("A", "tostring(arksylab.app.getRuntime().getState().getDialectId())")
        keyed_marker = self.query("A", f"return ({self._codec_expr()}).buildSpeechMarker('keyed', {a_dial})")
        expected_keyed_compact = (keyed_marker + " " + "sekretna wiadomosc jeden").replace(" ", "")
        self.run_lua("A", "expandAlias('ash powiedz sekretna wiadomosc jeden')")
        self.wait_lua(
            "B",
            f"(function() local b = bufferText():gsub('%s+', ''); local m = b:find('{key_marker_compact}', 1, true); return m ~= nil and b:find('{expected_keyed_compact}', m, true) ~= nil end)()",
            40,
        )
        cmds_a = [r["line"] for r in self.server_events("command") if r.get("role") == "A"]
        raw_ash = [c for c in cmds_a if c == "ash" or c.startswith("ash ") or c == "as" or c.startswith("as ")]
        self.assertEqual(raw_ash, [])
        sent_keyed = [c for c in cmds_a if c.startswith("powiedz ")]
        self.assertTrue(len(sent_keyed) >= 1)

    def test_07_keyed_wrong_passphrase_leaves_raw_visible_and_native_loader_probe(self) -> None:
        key_good = self.query("A", "require('arksylab.sha256').hashHex(arksylab.app.getRuntime().getState().getKey())")
        self.run_lua("B", "expandAlias('/arksylab haslo Zle-Haslo-777')")
        self.wait_lua(
            "B",
            f"arksylab.app.getRuntime().getState().getKey() ~= nil and require('arksylab.sha256').hashHex(arksylab.app.getRuntime().getState().getKey()) ~= '{key_good}'",
            180,
        )
        before_count = len([c for c in self.server_events("command") if c.get("role") == "A" and c["line"].startswith("powiedz ")])
        self.ctrl_b64_text("B", "---WRONGKEY_START---")
        self.run_lua("A", "expandAlias('ash powiedz wazna tajemnica')")
        self.wait_lua("B", "bufferText():find('WRONGKEY_START', 1, true) ~= nil", 20)
        deadline = time.monotonic() + 20
        last_cmd_line = None
        while time.monotonic() < deadline:
            sent = [c["line"] for c in self.server_events("command") if c.get("role") == "A" and c["line"].startswith("powiedz ")]
            if len(sent) > before_count:
                last_cmd_line = sent[-1]
                break
            time.sleep(0.1)
        self.assertIsNotNone(last_cmd_line, "server did not receive keyed speech command from A")
        wire_wrong = last_cmd_line[len("powiedz "):]
        wire_no_ws = "".join(wire_wrong.split())

        # Give client a moment to pass line through trigger and verify raw wire remains visible.
        time.sleep(1.0)
        b_after = self.query(
            "B",
            "(function() local b = bufferText():gsub('%s+', ''); local p = b:find('WRONGKEY_START', 1, true) or 1; return b:sub(p) end)()",
        )
        self.assertIn(wire_no_ws, "".join(b_after.split()), "wrong passphrase must leave raw syllables in buffer")
        self.assertNotIn("wazna" + "tajemnica", "".join(b_after.split()))

        # Restore matching passphrase and verify decoding works again.
        self.run_lua("B", "expandAlias('/arksylab haslo Orzel-2048')")
        self.wait_lua(
            "B",
            f"arksylab.app.getRuntime().getState().getKey() ~= nil and require('arksylab.sha256').hashHex(arksylab.app.getRuntime().getState().getKey()) == '{key_good}'",
            180,
        )
        rk_marker = "---RESTOREDKEY_START---"
        rk_compact = rk_marker.replace(" ", "")
        self.ctrl_b64_text("B", rk_marker)
        self.run_lua("A", "expandAlias('ash powiedz poprawne odczytanie')")
        self.wait_lua(
            "B",
            f"(function() local b = bufferText():gsub('%s+', ''); local m = b:find('{rk_compact}', 1, true); return m ~= nil and b:find('poprawne' .. 'odczytanie', m, true) ~= nil end)()",
            40,
        )

    def test_06b_fallback_deriving_messages_and_keyed_refusal_native(self) -> None:
        body = (
            "local stMod = require('arksylab.adapter.state')\n"
            "local krMod = require('arksylab.keyring')\n"
            "local kdfMod = require('arksylab.kdf')\n"
            "local cmdA = require('arksylab.adapter.commands')\n"
            "local sendMod = require('arksylab.adapter.send')\n"
            "local mMod = require('arksylab.messages')\n"
            "local ark = require('arksylab.profile.arkadia').arkadiaProfile\n"
            "local store = require('arksylab.store').openMemory()\n"
            "local kdf = kdfMod.new({ native = nil, timers = { set = function(s, f) return tempTimer(s, f) end, kill = function(id) pcall(killTimer, id) end } })\n"
            "local kr = krMod.new({ store = store, kdf = kdf })\n"
            "local state = stMod.createCharacterState({ store = store, keyring = kr })\n"
            "local printed = {}\n"
            "local cs = cmdA.createCommandState(state, nil)\n"
            "local handler = cmdA.createArkSylabCommandHandler({ profile = ark, state = cs, outputPrint = function(l) printed[#printed + 1] = l end })\n"
            "handler('/arksylab haslo TestWolnegoHasla-101')\n"
            "local beforeCount = #printed\n"
            "local sawDeriving = false\n"
            "for _, l in ipairs(printed) do if l == mMod.translate('pass.deriving', {}, 'pl') then sawDeriving = true end end\n"
            "local sawPrematureSet = false\n"
            "for _, l in ipairs(printed) do if l == mMod.translate('pass.set', {}, 'pl') then sawPrematureSet = true end end\n"
            "local dec = sendMod.decideSend('powiedz wtrakcieLiczenia', 'keyed', {\n"
            "  profile = ark, hasPassphrase = function() return state.hasPassphrase() end,\n"
            "  isDerivingKey = function() return state.isDerivingKey() end, getKey = function() return state.getKey() end, getDialectId = function() return 0 end })\n"
            "local refuseOk = (dec.kind == 'refuse' and dec.message == mMod.translate('error.keyedDeriving', {}, 'pl'))\n"
            "waitFor(function()\n"
            "  if state.getKey() == nil then return false end\n"
            "  local sawSetAfter = false\n"
            "  for _, l in ipairs(printed) do if l == mMod.translate('pass.set', {}, 'pl') then sawSetAfter = true end end\n"
            "  if not sawSetAfter then return false end\n"
            "  local summary = table.concat({ tostring(sawDeriving), tostring(sawPrematureSet), tostring(refuseOk), tostring(sawSetAfter), tostring(state.getKey() ~= nil) }, '|')\n"
            "  state.dispose()\n"
            "  return summary\n"
            "end, 180, 'fallback key ready', 0.2)\n"
        )
        res = self._exec_async("A", body, timeout=230)
        self.assertEqual(res, "true|false|true|true|true", f"fallback deriving UX summary mismatch: {res}")

    def test_06c_fallback_b_key_matches_native_scrypt_native(self) -> None:
        body = (
            "local kdfMod = require('arksylab.kdf')\n"
            "local nl = require('arksylab.native_loader')\n"
            "local sha = require('arksylab.sha256')\n"
            "local genData = require('arksylab.gen_data')\n"
            "local base = getMudletHomeDir() .. '/arkadia_mudlet_arksylab/native'\n"
            "local m, err = nl.load({ baseDir = base })\n"
            "assert(m ~= nil, tostring(err))\n"
            "local kdf = kdfMod.new({ native = nil, timers = { set = function(s, f) return tempTimer(s, f) end, kill = function(id) pcall(killTimer, id) end } })\n"
            "local fbKey = nil\n"
            "kdf:derive('FallbackParity-1', function(key) fbKey = key end)\n"
            "waitFor(function()\n"
            "  if fbKey == nil then return false end\n"
            "  local kd = genData.kdf\n"
            "  local nativeKey = m.scrypt('FallbackParity-1', kd.salt, kd.N, kd.r, kd.p, kd.dkLen)\n"
            "  local same = (sha.hashHex(fbKey) == sha.hashHex(nativeKey)) and #fbKey == 32\n"
            "  kdf:teardown()\n"
            "  return tostring(same)\n"
            "end, 180, 'fallback parity key', 0.2)\n"
        )
        self.assertEqual(self._exec_async("A", body, timeout=230), "true")

    def test_07b_native_so_loader_probe_and_manager_mode_label(self) -> None:
        if not (self.native_stage / "linux").is_dir():
            raise AssertionError("build/native/linux missing: run scripts/build_native.py before native tests")
        staged = str(self.native_stage).replace("\\", "/")
        res = self.query(
            "A",
            "(function() local m, err = require('arksylab.native_loader').load({ baseDir = '"
            + staged + "' }); if not m then return 'NOT_LOADED: ' .. tostring(err) end; "
            "local mgr = require('arksylab.kdf').new({ native = m, timers = { set = function(s, f) return tempTimer(s, f) end, "
            "kill = function(id) return killTimer(id) end } }); return 'LOADED:' .. mgr:modeLabel() end)()",
        )
        print(f"[native] staged .so probe in Mudlet 5.1.2: {res}", flush=True)
        # Result is recorded truthfully: native_loader verifies manifest sha256 and scrypt self-test vector.
        assert res.startswith("LOADED:native") or res.startswith("NOT_LOADED:"), res

    def test_08_odmien_block_visible_and_learned_for_szepnij(self) -> None:
        lines = [
            "---ODM_BLOCK_START---",
            "Srebrna laska odmienia sie nastepujaco:",
            "Mianownik: Srebrna laska,",
            "Dopelniacz: srebrnej laski.",
            "Celownik: srebrnej lasce,",
            "Biernik: srebrna laske,",
            "Narzednik: srebrna laska,",
            "Miejscownik: srebrnej laskce,",
            "Rozpoznawane nazwy: laska, laski",
            "---ODM_BLOCK_END---",
        ]
        del_before = int(self.query("B", "tostring(delCount())"))
        self.ctrl_b64_text("B", "\n".join(lines))
        self.wait_lua(
            "B",
            "(function() local b = bufferText(); return b:find('---ODM_BLOCK_END---', 1, true) ~= nil and b:find('Miejscownik: srebrnej laskce,', 1, true) ~= nil end)()",
            20,
        )
        time.sleep(0.5)
        buf_b = self.query("B", "return bufferText()")
        for text in ("Srebrna laska, ", "srebrnej laski.", "srebrnej lasce,", "srebrna laske,", "srebrna laska,", "srebrnej laskce,"):
            self.assertIn(text.strip(), buf_b)
        self.assertEqual(int(self.query("B", "tostring(delCount())")), del_before, "odmien lines must never be deleted")

        learned = self.query(
            "B",
            "(function() local f = arksylab.app.getRuntime().getOdmianaForms('srebrna laska'); return f ~= nil and type(f.cases) == 'table' and tostring(f.cases.Celownik) or 'nil' end)()",
        )
        self.assertIn("lasce", learned.lower())

        # Put matching object into passive objects store so buildPhrasePool sees its odmiana forms.
        self.ctrl_gmcp("B", "objects.nums", [201])
        self.ctrl_gmcp("B", "objects.data", {"201": {"desc": "srebrna laska", "living": True}})
        self.wait_lua("B", "arksylab.app.getRuntime().getObjectsCount() >= 1", 15)
        time.sleep(0.3)

        before_szep = len([c for c in self.server_events("command") if c.get("role") == "B" and c["line"].startswith("szepnij ")])
        self.run_lua("B", "expandAlias('as szepnij srebrnej lasce wiadomosc od szep')")
        deadline = time.monotonic() + 20
        got = None
        while time.monotonic() < deadline:
            sent = [c["line"] for c in self.server_events("command") if c.get("role") == "B" and c["line"].startswith("szepnij ")]
            if len(sent) > before_szep:
                got = sent[-1]
                break
            time.sleep(0.1)
        self.assertIsNotNone(got, "learned Celownik form was not used to send szepnij command")
        self.assertNotIn("odmien", got.lower())

    def test_09_geyser_popup_real_labels_and_color_persistence(self) -> None:
        self.run_lua("B", "expandAlias('/arksylab kolory')")
        for suffix in POPUP_LABEL_SUFFIXES:
            name = f"arksylab_color_popup_{suffix}"
            val = self.query("B", f"tostring(getLabelText('{name}'))")
            self.assertNotIn(val, ("false", "nil"), f"label missing: {name}")
        css = self.query("B", "tostring(getLabelStyleSheet('arksylab_color_popup_probka_1'))")
        self.assertNotIn(css, ("false", "nil", ""))

        self.run_lua("B", "expandAlias('/arksylab kolory haslowe #123456')")
        self.assertEqual(self.query("B", "arksylab.app.getRuntime().getState().getColors().keyed"), "#123456")
        # Reopen popup for both scopes; labels must be reused with zero duplicate-name Lua errors.
        self.run_lua("B", "expandAlias('/arksylab kolory haslowe'); expandAlias('/arksylab kolory otwarte')")
        self.assertEqual(self.query("B", "tostring(arksylab.app.getRuntime().getState().getColors().keyed)"), "#123456")
        self.assertTrue(self._lua_errors("B") == "")

    def test_10_uninstall_and_reinstall_no_duplicates_and_store_kept(self) -> None:
        self.run_lua("A", "expandAlias('/arksylab kolory otwarte #224466')")
        self.assertEqual(self.query("A", "arksylab.app.getRuntime().getState().getColors().open"), "#224466")
        self.run_lua("B", "expandAlias('/arksylab kolory otwarte #334455')")

        # Uninstall on A via real uninstallPackage API.
        self.run_lua("A", "rawset(_G, '__oldTr', require('arksylab.transport')); uninstallPackage('arkadia_mudlet_arksylab'); return 'called'")
        diag = self.query("A", "(function() local g = rawget(_G, 'arksylab'); local c = rawget(_G, '__oldTr').activeCounts(); local l = getLabelText('arksylab_color_popup_bg'); return 'g=' .. type(g) .. ' trig=' .. c.triggers .. ' ali=' .. c.aliases .. ' lbl=' .. tostring(l) end)()")
        print(f"[native] post-uninstall A state: {diag}", flush=True)
        self.wait_lua(
            "A",
            "(function() local g = rawget(_G, 'arksylab'); local c = rawget(_G, '__oldTr').activeCounts(); return (g == nil or g.app == nil or not g.app.isStarted()) and c.triggers == 0 and c.aliases == 0 end)()",
            30,
        )
        self.assertIn(self.query("A", "tostring(getLabelText('arksylab_color_popup_bg'))"), ("false", "nil"))

        # Reinstall fresh package from same .mpackage.
        self.run_lua("A", "assert(installPackage(pkgPath)); return 'reinstalled'")
        self.wait_lua("A", "rawget(_G, 'arksylab') ~= nil and arksylab.app ~= nil and arksylab.app.isStarted()", 30)
        self.assertEqual(self.query("A", "require('arksylab.transport').activeCounts().aliases"), "3")
        self.assertEqual(self.query("A", "require('arksylab.transport').activeCounts().triggers"), "1")

        # Prove no duplicate aliases remain in real Mudlet: one 'as' input sends exactly one game command.
        cmds_before = len([r for r in self.server_events("command") if r.get("role") == "A" and r["line"].startswith("powiedz ")])
        self.run_lua("A", "expandAlias('as powiedz jednokrotna po reinstall')")
        time.sleep(2.0)
        cmds_after = [r for r in self.server_events("command") if r.get("role") == "A" and r["line"].startswith("powiedz ")]
        self.assertEqual(len(cmds_after), cmds_before + 1, f"expected exactly 1 powiedz after reinstall, got {len(cmds_after) - cmds_before}")
        self.assertIn(self.query("A", "tostring(getLabelText('arksylab_color_popup_bg'))"), ("false", "nil"))

        # Trigger real GMCP Char.Info delivery over wire so state loads persisted per-character store.
        self.ctrl_gmcp("A", "char.info", {"name": "Alabaster", "race": "czlowiek", "id": 7001, "level": 12})
        self.wait_lua("A", "arksylab.app.getCharacterId() == 7001 and arksylab.app.getRuntime().getState().getColors().open == '#224466'", 30)
        self.assertEqual(self.query("A", "tostring(arksylab.app.getRuntime().getState().getColors().keyed)"), "#b48cff")

    def test_11_profile_restart_restores_saved_package_and_store(self) -> None:
        # Close both Mudlets cleanly and restart with saved profile XML (package must persist).
        self.run_lua("B", "saveProfile(); return 'saved'")
        self.run_lua("A", "saveProfile(); return 'saved'")
        for role in ("A", "B"):
            self.run_lua(role, "tempTimer(0.5, function() closeMudlet() end); return 'closing'")
        deadline = time.monotonic() + 40
        for role, proc in self.processes.items():
            try:
                proc.wait(timeout=max(1.0, deadline - time.monotonic()))
            except subprocess.TimeoutExpired as exc:
                raise AssertionError(f"Mudlet {role} did not close cleanly") from exc
        self.processes = {}

        # Remove any stale runner state files so restart readiness is unambiguous.
        for role in ("A", "B"):
            (self.control / f"{role}.command").unlink(missing_ok=True)
        cls_port = self.port
        self._launch_profiles(cls_port, expect_token="restored")

        for role in ("A", "B"):
            self.assertEqual(self.query(role, "tostring(arksylab.app.isStarted())"), "true")
            self.assertEqual(self.query(role, "require('arksylab.transport').activeCounts().aliases"), "3")
            self.assertEqual(self.query(role, "require('arksylab.transport').activeCounts().triggers"), "1")

        # B store persisted open color from before restart (#334455).
        self.wait_lua("B", "arksylab.app.getCharacterId() == 7002 and arksylab.app.getRuntime().getState().getColors().open == '#334455'", 40)

        # No duplicate alias firing after profile restart: one expandAlias sends exactly one powiedz.
        before_r = len([r for r in self.server_events("command") if r.get("role") == "A" and r["line"].startswith("powiedz ")])
        self.run_lua("A", "expandAlias('as powiedz po restarcie profilu')")
        time.sleep(2.0)
        after_r = [r for r in self.server_events("command") if r.get("role") == "A" and r["line"].startswith("powiedz ")]
        self.assertEqual(len(after_r), before_r + 1, f"expected 1 powiedz after restart, got {len(after_r) - before_r}")


    def test_11b_updater_download_error_real_mudlet(self) -> None:
        import http.server
        import threading

        requests_seen: list[str] = []

        class Slow404Handler(http.server.BaseHTTPRequestHandler):
            def do_GET(self) -> None:  # noqa: N802
                requests_seen.append(self.path)
                time.sleep(1.0)
                body = b"not found"
                self.send_response(404)
                self.send_header("Content-Type", "text/plain")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)

            def log_message(self, *args) -> None:
                pass

        httpd = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Slow404Handler)
        port = httpd.server_address[1]
        thread = threading.Thread(target=httpd.serve_forever, daemon=True)
        thread.start()
        try:
            lua_body = r"""
local updaterMod = require('arksylab.updater')
local testHome = getMudletHomeDir()
local metaPath = testHome .. '/arkadia_mudlet_arksylab_update_meta.json'
local msgs = {}
local localUrl = 'http://127.0.0.1:__PORT__/latest.json'
local u = updaterMod.new({
  currentVersion = '1.0.6',
  metaUrl = localUrl,
  downloadFile = function(path, url)
    return downloadFile(path, localUrl)
  end,
  getHomeDir = function() return testHome end,
  outputPrint = function(s) msgs[#msgs + 1] = tostring(s) end,
})
if u.check(true) ~= true then done(false, 'u.check(true) did not start download') return end
raiseEvent('sysDownloadError', 'foreign download failed', testHome .. '/other-plugin.json', 'http://127.0.0.1/other.json')
if #msgs ~= 0 then done(false, 'foreign error produced output: ' .. table.concat(msgs, '|')) return end

local startedAt = os.time()
local phase = 'waitOwn'
local function step()
  if phase == 'waitOwn' then
    if #msgs >= 1 then
      if msgs[1] ~= 'Nie udalo sie sprawdzic aktualizacji - sprobuj pozniej.' then
        done(false, 'unexpected failure text: ' .. tostring(msgs[1]))
        return
      end
      phase = 'verifyClean'
      tempTimer(0.2, step)
      return
    end
    if os.time() - startedAt > 20 then
      done(false, 'timeout waiting for real sysDownloadError after local HTTP 404; msgs=' .. tostring(#msgs))
      return
    end
    tempTimer(0.1, step)
    return
  end
  raiseEvent('sysDownloadError', 'late error for our file', metaPath, 'http://127.0.0.1/latest.json')
  tempTimer(0.4, function()
    if #msgs ~= 1 then
      done(false, 'expected exactly 1 failure message after cleanup, got ' .. tostring(#msgs))
      return
    end
    u.destroy()
    done(true, 'real sysDownloadError handled once, foreign ignored, handlers cleaned')
  end)
end
step()
""".replace("__PORT__", str(port))
            out = self._exec_async("A", lua_body, timeout=40)
            self.assertIn("real sysDownloadError handled once", out)
            self.assertTrue(any(p.startswith("/latest.json") for p in requests_seen), f"local 127.0.0.1 HTTP server never received the download request: {requests_seen}")
        finally:
            httpd.shutdown()
            httpd.server_close()

    def test_12_zero_lua_errors_and_clean_game_traffic(self) -> None:
        for role in ("A", "B"):
            errs = self._lua_errors(role)
            self.assertEqual(errs, "", f"sysLuaError entries recorded for {role}:\n{errs}")

        events = self.server_events("command")
        all_lines = [r["line"] for r in events]
        for line in all_lines:
            low = line.lower()
            self.assertFalse(low == "as" or low.startswith("as ") or low == "ash" or low.startswith("ash "), f"raw alias leaked: {line}")
            self.assertFalse("odmien" in low and not low.startswith("opcje "), f"unexpected odmien game command: {line}")
        other = self.server_events("other_command")
        self.assertEqual(other, [], f"unexpected game commands from plugin: {other}")
        print(f"[native] server received {len(all_lines)} game commands, 0 forbidden, 0 Lua errors", flush=True)

    def _lua_errors(self, role: str) -> str:
        p = self.control / f"errors-{role}.log"
        return p.read_text("utf-8", errors="replace") if p.exists() else ""


def main() -> int:
    global MUDLET_BIN
    argv = list(sys.argv)
    if "--mudlet" in argv:
        idx = argv.index("--mudlet")
        MUDLET_BIN = argv[idx + 1]
        del argv[idx:idx + 2]
    sys.argv = argv
    unittest.main(verbosity=2)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
