"""Cross-platform runner for tests/lua/run.lua with an explicit Lua 5.1.5 binary."""
import os
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def find_lua_bin(root=ROOT):
    root = Path(root)
    env_bin = os.environ.get("LUA_BIN")
    if env_bin:
        if not os.path.isfile(env_bin):
            raise RuntimeError("LUA_BIN set but file not found: " + env_bin)
        return env_bin
    for candidate in (root / "build" / "lua515" / "lua.exe", root / "build" / "lua515" / "lua"):
        if candidate.is_file():
            return str(candidate)
    found = shutil.which("lua5.1") or shutil.which("lua")
    if found:
        return found
    raise RuntimeError("no Lua 5.1 interpreter found; build with scripts/build_native.py --with-lua")


def main():
    lua_bin = find_lua_bin(ROOT)
    proc = subprocess.run(
        [lua_bin, str(ROOT / "tests" / "lua" / "run.lua")],
        cwd=str(ROOT),
    )
    return proc.returncode


if __name__ == "__main__":
    sys.exit(main())
