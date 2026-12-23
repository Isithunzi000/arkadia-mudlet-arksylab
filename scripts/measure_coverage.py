#!/usr/bin/env python3
"""Measure executable-line coverage of src/arksylab/*.lua under PUC Lua 5.1.5.

Uses a tiny C line-hook module (compiled against the Lua 5.1 headers) and luac -l
to enumerate instruction-bearing source lines. Fails if any test fails, is
skipped, or if executable-line coverage is below --min (default 100).
"""
import argparse
import os
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def find_luac(lua_bin):
    env_luac = os.environ.get("LUAC_BIN")
    if env_luac and os.path.isfile(env_luac):
        return env_luac
    sibling = os.path.join(os.path.dirname(os.path.abspath(lua_bin)), "luac")
    if os.path.isfile(sibling):
        return sibling
    found = shutil.which("luac5.1") or shutil.which("luac")
    if found:
        return found
    raise SystemExit("luac not found; pass --luac or set LUAC_BIN")


def find_lua_include(explicit):
    candidates = []
    if explicit:
        candidates.append(explicit)
    for env in ("LUA_INCLUDE_DIR", "LUA_SRC"):
        if os.environ.get(env):
            candidates.append(os.environ[env])
    candidates.append(os.path.join(ROOT, "vendor_cache", "lua-5.1.5", "src"))
    for c in candidates:
        if os.path.isfile(os.path.join(c, "lua.h")):
            return c
    raise SystemExit("lua.h not found; pass --lua-include pointing at Lua 5.1 headers")


def executable_lines(luac, rel_path):
    """Return coverable source lines.

    Lua 5.1's line hook only reports the line of the next instruction about to run,
    so pure-JMP lines (loop back edges, forward branch hops) never emit a hook event.
    Also, PUC Lua 5.1 implements Lua-to-Lua TAILCALL by frame replacement, so the
    implicit RETURN instruction directly after TAILCALL is never executed.
    Lines are coverable when at least one instruction on them is neither JMP nor
    such an unreachable post-TAILCALL RETURN.
    """
    out = subprocess.run(
        [luac, "-l", os.path.join(ROOT, rel_path)],
        cwd=ROOT, capture_output=True, text=True, check=True,
    ).stdout
    ops = []
    for raw in out.splitlines():
        m = re.match(r"^\s*(\d+)\s+\[(\d+)\]\s+(\S+)", raw)
        if m:
            ops.append((int(m.group(2)), m.group(3)))
    per_line = {}
    for idx, (ln, op) in enumerate(ops):
        if op == "JMP":
            continue
        if op == "RETURN" and idx > 0 and ops[idx - 1][1] == "TAILCALL":
            continue
        per_line.setdefault(ln, []).append(op)
    return {ln for ln, v in per_line.items() if v}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--lua", default=os.environ.get("LUA_BIN") or os.path.join(ROOT, "build", "lua515", "lua"))
    ap.add_argument("--luac", default=None)
    ap.add_argument("--lua-include", default=None)
    ap.add_argument("--min", type=float, default=100.0)
    ap.add_argument("--report", default=None, help="write JSON summary to this path")
    args = ap.parse_args()

    lua_bin = os.path.abspath(args.lua)
    if not os.path.isfile(lua_bin):
        raise SystemExit("lua binary not found: " + lua_bin)
    luac = args.luac or find_luac(lua_bin)
    lua_inc = find_lua_include(args.lua_include)
    cc = os.environ.get("CC") or shutil.which("cc") or shutil.which("gcc")
    if not cc:
        raise SystemExit("C compiler not found (set CC)")

    expected = {}
    for dp, _, fns in os.walk(os.path.join(ROOT, "src", "arksylab")):
        for fn in sorted(fns):
            if fn.endswith(".lua"):
                rel = os.path.relpath(os.path.join(dp, fn), ROOT).replace(os.sep, "/")
                expected[rel] = executable_lines(luac, rel)

    with tempfile.TemporaryDirectory(prefix="arksylab_cov_") as tmp:
        so_path = os.path.join(tmp, "covhook.so")
        dump_path = os.path.join(tmp, "covered.txt")
        runner_path = os.path.join(tmp, "run_cov.lua")
        subprocess.run(
            [cc, "-O2", "-shared", "-fPIC", "-I" + lua_inc,
             os.path.join(ROOT, "scripts", "coverage_hook.c"), "-o", so_path],
            check=True,
        )
        with open(runner_path, "w", encoding="ascii") as f:
            f.write(
                "local m = assert(package.loadlib(%r, 'luaopen_covhook'))\n"
                "local cov = m()\n"
                "local origExit = os.exit\n"
                "os.exit = function(code)\n"
                "  cov.dump(%r)\n"
                "  origExit(code)\n"
                "end\n"
                "arg = { [0] = %r }\n"
                "cov.start()\n"
                "dofile(%r)\n" % (so_path, dump_path, os.path.join(ROOT, "tests", "lua", "run.lua"), os.path.join(ROOT, "tests", "lua", "run.lua"))
            )
        env = dict(os.environ)
        env["LUA_PATH"] = os.path.join(ROOT, "src", "?.lua") + ";" + os.path.join(ROOT, "src", "?", "init.lua") + ";" + os.path.join(ROOT, "tests", "lua", "?.lua") + ";;"
        proc = subprocess.run([lua_bin, runner_path], cwd=ROOT, env=env, capture_output=True, text=True)
        sys.stdout.write(proc.stdout)
        sys.stderr.write(proc.stderr)
        summary_re = re.search(r"SUMMARY lua: (\d+) passed, (\d+) failed, skipped: (\d+)", proc.stdout)
        if proc.returncode != 0 or not summary_re:
            raise SystemExit("lua test run failed under coverage")
        if int(summary_re.group(2)) != 0 or int(summary_re.group(3)) != 0:
            raise SystemExit("lua test failures or skips under coverage")

        hit = set()
        with open(dump_path, encoding="utf-8") as hf:
            for line in hf:
                p, n = line.rstrip("\n").rsplit("\t", 1)
                hit.add((p, int(n)))

    total, covered = 0, 0
    missing = {}
    for rel in sorted(expected):
        exp = expected[rel]
        got = {n for (p, n) in hit if p == rel}
        unc = sorted(exp - got)
        total += len(exp)
        covered += len(exp) - len(unc)
        if unc:
            missing[rel] = unc

    pct = (100.0 * covered / total) if total else 0.0
    print("COVERAGE executable lines: %d/%d (%.3f%%), uncovered lines: %d" % (covered, total, pct, sum(len(v) for v in missing.values())))
    for rel, lines in missing.items():
        print("UNCOVERED %s: %s" % (rel, ",".join(str(x) for x in lines)))
    if args.report:
        import json
        with open(args.report, "w", encoding="utf-8") as rf:
            json.dump({"total": total, "covered": covered, "percent": pct, "uncovered": missing}, rf, indent=2)
    if pct + 1e-9 < args.min:
        raise SystemExit("line coverage %.3f%% below required %.3f%%" % (pct, args.min))


if __name__ == "__main__":
    main()
