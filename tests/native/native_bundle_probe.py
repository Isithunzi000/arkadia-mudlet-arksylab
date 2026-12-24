#!/usr/bin/env python3
"""Offline real-Mudlet probe verifying bundled native KDF inside an installed .mpackage.

Runs on Linux, Windows and macOS using only Python stdlib. Launches official Mudlet with
--offline, blocks Lua downloadFile/openUrl, pre-seeds updater cache, installs .mpackage and
asserts:
  1. native_loader.load from <getMudletHomeDir()>/<package>/native succeeds in real Mudlet;
  2. kdf manager with that native module reports modeLabel() == 'native';
  3. fresh /arksylab haslo derives key synchronously (< 2 s CPU) and prints pass.set only;
  4. keyed decideSend encodes immediately after haslo (kind == 'game');
  5. /arksylab pomoc includes /arksylab aktualizuj;
  6. zero sysLuaError entries during probe.

Never connects to any game server and never contacts external URLs.
"""
from __future__ import annotations

import argparse
import os
import shutil
import signal
import struct
import subprocess
import sys
import tempfile
import time
import xml.sax.saxutils as xml_escape
from pathlib import Path

PROFILE_NAME = "AsylProbe"


def qstring(value: str) -> bytes:
    encoded = value.encode("utf-16-be")
    return struct.pack(">I", len(encoded)) + encoded


def profile_xml(script: str) -> str:
    return (
        '<?xml version="1.0" encoding="UTF-8"?>\n'
        '<!DOCTYPE MudletPackage>\n'
        '<MudletPackage version="1.001">\n'
        '<ScriptPackage><Script isActive="yes" isFolder="no"><name>ArkSylab native bundle probe</name>'
        '<eventHandlerList /><script>'
        + xml_escape.escape(script)
        + '</script></Script></ScriptPackage>\n'
        '</MudletPackage>\n'
    )


def lua_literal(value: str) -> str:
    import json
    return json.dumps(value, ensure_ascii=True)


def build_script(work: str, mpackage: str) -> str:
    result_path = (work + "/result.txt").replace("\\", "/")
    lua_err_path = (work + "/lua_errors.log").replace("\\", "/")
    tpl = r'''
local resultPath = __RESULT_PATH__
local luaErrPath = __LUA_ERR_PATH__
downloadFile = function() return false end
openUrl = function() return false end

local function appendFile(path, text)
  local f = io.open(path, "ab")
  if f then f:write(text); f:close() end
end

local function writeResult(text)
  local tmp = resultPath .. ".tmp"
  local f = io.open(tmp, "wb")
  if f then f:write(text); f:close() end
  pcall(os.remove, resultPath)
  pcall(os.rename, tmp, resultPath)
end

local function finishProbe(text)
  writeResult(text)
  tempTimer(0.5, function()
    if type(closeMudlet) == "function" then pcall(closeMudlet) end
  end)
end

local progressPath = resultPath .. ".progress"
local function mark(msg)
  local f = io.open(progressPath, "ab")
  if f then f:write(msg .. "\n"); f:close() end
end
mark("script loaded")

registerAnonymousEventHandler("sysLuaError", function(...)
  local parts = {}
  for _, v in ipairs({ ... }) do parts[#parts + 1] = tostring(v) end
  appendFile(luaErrPath, table.concat(parts, " | ") .. "\n")
end)

local started = false
registerAnonymousEventHandler("sysLoadEvent", function()
  if started then return end
  started = true
  mark("sysLoadEvent")
  tempTimer(0.3, function()
    mark("timer03 before installPackage")
    local home = getMudletHomeDir()
    local cache = home .. "/arkadia_mudlet_arksylab_update_cache.lua"
    local cf = io.open(cache, "wb")
    if cf then
      cf:write('return { ["lastCheck"] = ' .. tostring(os.time()) .. ', ["knownLatest"] = "0.0.1" }\n')
      cf:close()
    end

    local okPkg, errPkg = installPackage(__MPACKAGE__)
    if not okPkg then
      finishProbe("PROBE_FAIL installPackage: " .. tostring(errPkg))
      return
    end

    mark("after installPackage")
    tempTimer(1.5, function()
      mark("timer15 enter")
      local okRun, errRun = xpcall(function()
        if type(rawget(_G, "arksylab")) ~= "table" or arksylab.app == nil or not arksylab.app.isStarted() then
          error("arksylab app not started after package install")
        end
        local app = arksylab.app
        local baseDir = home .. "/arkadia_mudlet_arksylab/native"
        local nl = require("arksylab.native_loader")
        mark("before native_loader")
        local m, lerr = nl.load({ baseDir = baseDir })
        mark("after native_loader " .. tostring(m ~= nil))
        if not m then
          error("native_loader failed from installed package: " .. tostring(lerr))
        end

        local timers = { set = function(s, f) return tempTimer(s, f) end, kill = function(id) pcall(killTimer, id) end }
        local mgr = require("arksylab.kdf").new({ native = m, timers = timers })
        if mgr:modeLabel() ~= "native" then
          error("expected modeLabel native, got " .. tostring(mgr:modeLabel()))
        end
        local mgrB = require("arksylab.kdf").new({ native = nil, timers = timers })
        if mgrB:modeLabel() ~= "fallback_b" then
          error("fallback manager modeLabel mismatch")
        end

        local state = app.getRuntime().getState()
        local savedEcho = rawget(_G, "echo")
        local captured = {}
        rawset(_G, "echo", function(t)
          captured[#captured + 1] = tostring(t)
          if savedEcho then savedEcho(t) end
        end)
        local c0 = os.clock()
        mark("before haslo")
        app.handleCommandInput("/arksylab haslo ProbeNative-101")
        mark("after haslo")
        local elapsedMs = (os.clock() - c0) * 1000
        rawset(_G, "echo", savedEcho)

        local key = state.getKey()
        if type(key) ~= "string" or #key ~= 32 then
          error("native session key not ready synchronously after haslo (elapsedMs=" .. tostring(elapsedMs) .. ")")
        end
        if elapsedMs > 2000 then
          error("native derivation unexpectedly slow ms=" .. tostring(elapsedMs))
        end
        local mMsg = require("arksylab.messages")
        local joined = table.concat(captured, "\n")
        if not joined:find(mMsg.translate("pass.set", {}, "pl"), 1, true) then
          error("pass.set confirmation missing in captured output")
        end
        if joined:find(mMsg.translate("pass.deriving", {}, "pl"), 1, true) then
          error("unexpected pending deriving message on synchronous native path")
        end

        mark("before decideSend")
        local sendMod = require("arksylab.adapter.send")
        local rngBytes = m.random_bytes(32)
        if type(rngBytes) ~= "string" or #rngBytes ~= 32 then
          error("native random_bytes(32) failed on this platform")
        end
        local dec = sendMod.decideSend("powiedz natychmiast", "keyed", {
          profile = require("arksylab.profile.arkadia").arkadiaProfile,
          hasPassphrase = function() return state.hasPassphrase() end,
          isDerivingKey = function() return state.isDerivingKey() end,
          getKey = function() return state.getKey() end,
          getDialectId = function() return state.getDialectId() end,
          hasCsprng = function() return true end,
          rng = function(n) return m.random_bytes(n) end,
        })
        if type(dec) ~= "table" or dec.kind ~= "game" then
          error("keyed decideSend failed immediately after haslo: " .. tostring(type(dec) == "table" and (dec.message or dec.kind) or dec))
        end

        local helpLines = {}
        require("arksylab.adapter.commands").runPluginCommand("pomoc", {
          profile = require("arksylab.profile.arkadia").arkadiaProfile,
          outputPrint = function(l) helpLines[#helpLines + 1] = l end,
        })
        if not table.concat(helpLines, "\n"):find("/arksylab aktualizuj", 1, true) then
          error("help missing /arksylab aktualizuj")
        end

        mark("all checks passed")
        finishProbe(string.format("PROBE_OK native=1 key=1 help=1 cpuMs=%.1f", elapsedMs))
      end, debug.traceback)
      if not okRun then
        finishProbe("PROBE_FAIL " .. tostring(errRun))
      end
    end)
  end)
end)
'''
    return (
        tpl.replace("__RESULT_PATH__", lua_literal(result_path))
        .replace("__LUA_ERR_PATH__", lua_literal(lua_err_path))
        .replace("__MPACKAGE__", lua_literal(mpackage.replace("\\", "/")))
    )


def prepare_apple_bundle_shim(mudlet_bin: str, shim_path: str, env_out: dict) -> None:
    app_bundle = None
    for parent in Path(mudlet_bin).parents:
        if parent.suffix == ".app":
            app_bundle = str(parent)
            break
    if app_bundle is None:
        raise SystemExit("cannot locate .app bundle for " + mudlet_bin)
    shim_abs = os.path.abspath(shim_path)
    if not os.path.isfile(shim_abs):
        raise SystemExit("shim dylib not found: " + shim_abs)
    proc = subprocess.run(
        ["codesign", "--force", "--deep", "--sign", "-", app_bundle],
        capture_output=True, text=True, timeout=120,
    )
    if getattr(proc, "returncode", 0) != 0:
        raise SystemExit("codesign failed: " + (proc.stderr or proc.stdout or ""))
    env_out["DYLD_INSERT_LIBRARIES"] = shim_abs
    env_out["DYLD_FORCE_FLAT_NAMESPACE"] = "1"


def find_binary(mudlet_arg: str) -> str:
    p = Path(mudlet_arg)
    if p.is_file():
        return str(p)
    raise SystemExit("mudlet binary not found: " + mudlet_arg)


def terminate_process(proc: subprocess.Popen) -> None:
    if proc.poll() is not None:
        return
    try:
        if os.name == "nt":
            subprocess.run(["taskkill", "/PID", str(proc.pid), "/T", "/F"], capture_output=True, timeout=20)
        else:
            os.killpg(proc.pid, signal.SIGKILL)
    except Exception:
        try:
            proc.kill()
        except Exception:
            pass
    if sys.platform == "darwin":
        try:
            subprocess.run(["pkill", "-x", "mudlet"], capture_output=True, timeout=10)
        except Exception:
            pass
    try:
        proc.wait(timeout=15)
    except Exception:
        pass


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--mudlet", required=True)
    ap.add_argument("--mpackage", required=True)
    ap.add_argument("--work", default=None)
    ap.add_argument("--keep-work", action="store_true")
    ap.add_argument("--shim", default=None)
    args = ap.parse_args()

    mudlet_bin = find_binary(args.mudlet)
    mpackage = os.path.abspath(args.mpackage)
    if not os.path.isfile(mpackage):
        raise SystemExit("mpackage not found: " + mpackage)

    work = args.work or tempfile.mkdtemp(prefix="arksylab-bundle-probe-")
    work = os.path.abspath(work)
    os.makedirs(work, exist_ok=True)
    home = os.path.join(work, "home")
    os.makedirs(home, exist_ok=True)
    tmp_dir = os.path.join(work, "tmp")
    os.makedirs(tmp_dir, exist_ok=True)

    if sys.platform == "darwin":
        conf_dir = os.path.join(work, "conf")
        cur = os.path.join(conf_dir, "profiles", PROFILE_NAME, "current")
        os.makedirs(cur, exist_ok=True)
        prof_base = os.path.join(conf_dir, "profiles", PROFILE_NAME)
        with open(os.path.join(cur, "2026-01-01#00-00-00.xml"), "w", encoding="utf-8") as f:
            f.write(profile_xml(build_script(work, mpackage)))
        with open(os.path.join(prof_base, "url"), "wb") as f:
            f.write(qstring("127.0.0.1"))
        with open(os.path.join(prof_base, "port"), "wb") as f:
            f.write(qstring("0"))
        with open(os.path.join(conf_dir, "Mudlet.ini"), "w", encoding="utf-8") as f:
            f.write("[DBLSQD]\nautoDownload=false\n")
        import pwd
        real_home = pwd.getpwuid(os.getuid()).pw_dir
        home_marker_dirs = [os.path.join(real_home, ".config", "mudlet")]
        conf_posix = Path(conf_dir).as_posix()
        for mdir in home_marker_dirs:
            os.makedirs(mdir, exist_ok=True)
            with open(os.path.join(mdir, "portable.txt"), "w", encoding="utf-8") as mf:
                mf.write(conf_posix + "\n")
    else:
        for croot in (os.path.join(home, ".config", "mudlet"), os.path.join(home, ".config", "Mudlet"),
                      os.path.join(home, "AppData", "Roaming", "mudlet"), os.path.join(home, "AppData", "Roaming", "Mudlet"),
                      os.path.join(home, "AppData", "Roaming", "Mudlet", "mudlet"), os.path.join(home, "AppData", "Roaming", "mudlet", "Mudlet")):
            cur = os.path.join(croot, "profiles", PROFILE_NAME, "current")
            os.makedirs(cur, exist_ok=True)
            base = os.path.join(croot, "profiles", PROFILE_NAME)
            with open(os.path.join(cur, "2026-01-01#00-00-00.xml"), "w", encoding="utf-8") as f:
                f.write(profile_xml(build_script(work, mpackage)))
            with open(os.path.join(base, "url"), "wb") as f:
                f.write(qstring("127.0.0.1"))
            with open(os.path.join(base, "port"), "wb") as f:
                f.write(qstring("0"))
            with open(os.path.join(croot, "Mudlet.ini"), "w", encoding="utf-8") as f:
                f.write("[DBLSQD]\nautoDownload=false\n")

    env = dict(os.environ)
    is_darwin = sys.platform == "darwin"
    env.update({
        "HOME": (pwd.getpwuid(os.getuid()).pw_dir if (is_darwin and os.name != "nt") else home) if is_darwin else home,
        "USERPROFILE": home,
        "APPDATA": os.path.join(home, "AppData", "Roaming"),
        "LOCALAPPDATA": os.path.join(home, "AppData", "Local"),
        "XDG_CONFIG_HOME": os.path.join(home if not is_darwin else env["HOME"], ".config"),
        "XDG_DATA_HOME": os.path.join(home, ".local", "share"),
        "TMPDIR": tmp_dir,
        "TEMP": tmp_dir,
        "TMP": tmp_dir,
        "MUDLET_TEST_MODE": "1",
        "MUDLET_PROFILES": PROFILE_NAME,
        "LIBGL_ALWAYS_SOFTWARE": "1",
        "QT_LOGGING_RULES": ("qt.*.debug=false" if is_darwin else "*.debug=false"),
    })

    if sys.platform == "darwin":
        env["QT_MEDIA_BACKEND"] = os.environ.get("QT_MEDIA_BACKEND", "ffmpeg")
        if args.shim:
            prepare_apple_bundle_shim(mudlet_bin, args.shim, env)

    try:
        ver = subprocess.run(
            [mudlet_bin, "--version"],
            cwd=work, env=env, capture_output=True, text=True, timeout=60,
        )
        print(f"[bundle-probe] preflight --version rc={ver.returncode} out={(ver.stdout or '').strip()[:200]} err={(ver.stderr or '').strip()[-400:]}", flush=True)
    except Exception as exc:
        print(f"[bundle-probe] preflight --version exception: {exc}", flush=True)

    result_file = os.path.join(work, "result.txt")
    mudlet_log = os.path.join(work, "mudlet.out")
    proc = None
    try:
        with open(mudlet_log, "wb") as lf:
            kwargs = {"cwd": work, "env": env, "stdout": lf, "stderr": subprocess.STDOUT}
            if os.name != "nt":
                kwargs["start_new_session"] = True
            else:
                kwargs["creationflags"] = getattr(subprocess, "CREATE_NEW_PROCESS_GROUP", 0)
            launch_cmd = [mudlet_bin, "--offline", "--profile=" + PROFILE_NAME]
            proc = subprocess.Popen(launch_cmd, **kwargs)
        deadline = time.monotonic() + 150
        text = ""
        while time.monotonic() < deadline:
            if os.path.isfile(result_file):
                text = Path(result_file).read_text("utf-8", errors="replace").strip()
                if text:
                    break
            if proc.poll() is not None:
                time.sleep(2.0)
                if os.path.isfile(result_file):
                    text = Path(result_file).read_text("utf-8", errors="replace").strip()
                    if text:
                        break
                raise RuntimeError("mudlet exited early rc=" + str(proc.returncode))
            time.sleep(0.5)

        if not text:
            raise RuntimeError("timeout waiting for probe result after 150s")

        lua_err_file = os.path.join(work, "lua_errors.log")
        lua_errs = Path(lua_err_file).read_text("utf-8", errors="replace").strip() if os.path.isfile(lua_err_file) else ""
        print("[bundle-probe] result:", text, flush=True)
        print("[bundle-probe] lua_errors:", lua_errs or "(none)", flush=True)
        if lua_errs:
            raise RuntimeError("sysLuaError recorded during probe: " + lua_errs)
        if not text.startswith("PROBE_OK "):
            raise RuntimeError("probe reported failure: " + text)
        return 0
    except Exception as exc:
        print("[bundle-probe] ERROR:", exc, file=sys.stderr, flush=True)
        prog_file = result_file + ".progress"
        if os.path.isfile(prog_file):
            print("[bundle-probe] progress:\n" + Path(prog_file).read_text("utf-8", errors="replace"), file=sys.stderr, flush=True)
        if sys.platform == "darwin":
            try:
                lenv = dict(env)
                lenv["QT_LOGGING_RULES"] = "*.debug=true"
                ldbg = subprocess.run(
                    [
                        "lldb", "-b",
                        "-o", "settings set target.input-path /dev/null",
                        "-o", "run",
                        "-k", "bt 60",
                        "-k", "quit",
                        "--", mudlet_bin, "--offline", "--profile=" + PROFILE_NAME,
                    ],
                    cwd=work, env=lenv, capture_output=True, text=True, timeout=60,
                )
                ltxt = (ldbg.stdout or "") + "\n" + (ldbg.stderr or "")
                print("[bundle-probe] lldb diagnostic tail:\n" + "\n".join(ltxt.splitlines()[-140:]), file=sys.stderr, flush=True)
            except Exception as llex:
                print("[bundle-probe] lldb diagnostic failed: " + str(llex), file=sys.stderr, flush=True)
        if os.path.isfile(mudlet_log):
            tail = Path(mudlet_log).read_text("utf-8", errors="replace").splitlines()[-40:]
            print("[bundle-probe] mudlet.out tail:", "\n".join(tail), file=sys.stderr, flush=True)
        if sys.platform == "darwin":
            try:
                lg = subprocess.run(
                    ["log", "show", "--last", "4m", "--info", "--debug", "--style", "compact", "--predicate", 'process == "mudlet" OR process == "ReportCrash"'],
                    capture_output=True, text=True, timeout=45,
                )
                all_lg = (lg.stdout or "").splitlines()
                cfg_lines = [x for x in all_lg if "using config dir" in x or "Profile" in x or "profiles" in x or "loaded" in x or "qFatal" in x or "WARN" in x][-30:]
                print("[bundle-probe] config lines:\n" + "\n".join(cfg_lines), file=sys.stderr, flush=True)
                print("[bundle-probe] log show tail:\n" + "\n".join(all_lg[-60:]), file=sys.stderr, flush=True)
            except Exception as lex:
                print("[bundle-probe] log show failed: " + str(lex), file=sys.stderr, flush=True)
            for rep_root in (
                os.path.join(home, "Library", "Logs", "DiagnosticReports"),
                "/Users/runner/Library/Logs/DiagnosticReports",
                "/Library/Logs/DiagnosticReports",
            ):
                if os.path.isdir(rep_root):
                    now_ts = time.time()
                    mudlet_ips = [
                        os.path.join(rep_root, f) for f in os.listdir(rep_root)
                        if f.endswith(".ips") and f.lower().startswith("mudlet")
                        and now_ts - os.path.getmtime(os.path.join(rep_root, f)) < 1200
                    ]
                    ips = sorted(mudlet_ips, key=lambda p: os.path.getmtime(p), reverse=True)[:2]
                    for ip in ips:
                        try:
                            txt = Path(ip).read_text("utf-8", errors="replace")
                            print("[bundle-probe] crash report " + ip + " head:\n" + txt[:6000], file=sys.stderr, flush=True)
                        except Exception as rex:
                            print("[bundle-probe] read crash report failed: " + str(rex), file=sys.stderr, flush=True)
        return 1
    finally:
        if proc is not None:
            terminate_process(proc)
        if not args.keep_work and os.path.isdir(work):
            shutil.rmtree(work, ignore_errors=True)


if __name__ == "__main__":
    raise SystemExit(main())
