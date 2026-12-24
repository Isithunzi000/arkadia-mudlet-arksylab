"""Build the self-contained native arksylab_kdf module for Lua 5.1.

Outputs:
  build/native/<platform>/arksylab_kdf_<sha12>.<ext> (hashed filename in manifest)
  build/native/<platform>/manifest.lua   (sha256, size, file, abi, version)
With --with-lua also builds a standalone PUC Lua 5.1.5 interpreter into
  build/lua515/lua[.exe]  (with export of Lua symbols for package.loadlib tests).
"""
import argparse
import hashlib
import io
import json
import os
import re
import shutil
import subprocess
import sys
import tarfile
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
LUA_VERSION = "5.1.5"
LUA_TARBALL_URL = "https://www.lua.org/ftp/lua-5.1.5.tar.gz"
LUA_TARBALL_SHA256 = "2640fc56a795f29d28ef15e13c34a47e223960b0240e8cb0a82d9b0738695333"
LUA_MARKER = ".lua515-source-verified"

EXT_BY_PLATFORM = {"linux": ".so", "macos": ".dylib", "windows": ".dll"}


def current_platform():
    if sys.platform.startswith("win") or sys.platform == "cygwin":
        return "windows"
    if sys.platform == "darwin":
        return "macos"
    return "linux"


def ensure_lua_source(root=ROOT):
    lua_root = Path(root) / "vendor_cache" / ("lua-" + LUA_VERSION)
    marker = lua_root / LUA_MARKER
    if (lua_root / "src" / "lua.h").is_file() and marker.is_file():
        if marker.read_text(encoding="utf-8").strip() == LUA_TARBALL_SHA256:
            return lua_root / "src"

    req = urllib.request.Request(LUA_TARBALL_URL, headers={"User-Agent": "arksylab-native-build"})
    with urllib.request.urlopen(req, timeout=60) as resp:
        raw = resp.read()
    digest = hashlib.sha256(raw).hexdigest()
    if digest != LUA_TARBALL_SHA256:
        raise RuntimeError("lua-5.1.5 tarball sha256 mismatch: " + digest)

    vendor = Path(root) / "vendor_cache"
    vendor.mkdir(parents=True, exist_ok=True)
    tmp = vendor / (".lua-unpack-%d" % os.getpid())
    tmp_dest = vendor / (".lua-dest-%d" % os.getpid())
    for p in (tmp, tmp_dest):
        if p.exists():
            shutil.rmtree(p)
    try:
        tmp.mkdir(parents=True)
        with tarfile.open(fileobj=io.BytesIO(raw), mode="r:gz") as tf:
            tf.extractall(path=str(tmp), filter="data")
        entries = list(tmp.iterdir())
        if len(entries) != 1 or not entries[0].is_dir():
            raise RuntimeError("unexpected lua tarball layout")
        os.rename(str(entries[0]), str(tmp_dest))
        (tmp_dest / LUA_MARKER).write_text(LUA_TARBALL_SHA256 + "\n", encoding="utf-8")
        old = vendor / (".lua-old-%d" % os.getpid())
        if old.exists():
            shutil.rmtree(old)
        if lua_root.exists():
            os.rename(str(lua_root), str(old))
        os.rename(str(tmp_dest), str(lua_root))
        if old.exists():
            shutil.rmtree(old)
    finally:
        for p in (tmp, tmp_dest):
            if p.exists():
                shutil.rmtree(p)
    return lua_root / "src"


def pick_compiler(plat):
    env_cc = os.environ.get("CC")
    if env_cc:
        return env_cc
    if plat == "windows":
        return "gcc"
    return "cc"


def run_cmd(cmd):
    proc = subprocess.run(cmd, capture_output=True, text=True, timeout=180)
    if proc.returncode != 0:
        sys.stderr.write(proc.stdout or "")
        sys.stderr.write(proc.stderr or "")
        raise RuntimeError("command failed (%d): %s" % (proc.returncode, " ".join(str(c) for c in cmd[:3])))
    return proc


def build_native_lib(root=ROOT, plat=None):
    root = Path(root)
    plat = plat or current_platform()
    if plat not in EXT_BY_PLATFORM:
        raise ValueError("unsupported platform: " + str(plat))
    lua_src = ensure_lua_source(root)
    out_dir = root / "build" / "native" / plat
    out_dir.mkdir(parents=True, exist_ok=True)
    ext = EXT_BY_PLATFORM[plat]
    out_lib = out_dir / ("arksylab_kdf" + ext)
    c_source = root / "native" / "arksylab_kdf.c"
    cc = pick_compiler(plat)

    common = [cc, "-O2", "-Wall", "-Wextra", "-Werror=implicit-function-declaration", "-I" + str(lua_src)]
    src_arg = str(c_source)
    if plat == "linux":
        cmd = common + ["-fPIC", "-shared", "-static-libgcc", src_arg, "-o", str(out_lib)]
        run_cmd(cmd)
    elif plat == "macos":
        # Universal2 binary for both Intel (x86_64) and Apple Silicon (arm64) Mudlet.app builds.
        tmp_x86 = out_dir / ".arksylab_kdf_x86_64.dylib"
        tmp_arm = out_dir / ".arksylab_kdf_arm64.dylib"
        tmp_uni = out_dir / ".arksylab_kdf_universal.dylib"
        try:
            for arch, tmp_out in (("x86_64", tmp_x86), ("arm64", tmp_arm)):
                cmd = common + ["-arch", arch, "-mmacosx-version-min=11.0", "-fPIC", "-dynamiclib",
                                "-undefined", "dynamic_lookup", src_arg, "-o", str(tmp_out)]
                run_cmd(cmd)
            run_cmd(["lipo", "-create", str(tmp_x86), str(tmp_arm), "-output", str(tmp_uni)])
            archs_out = run_cmd(["lipo", "-archs", str(tmp_uni)]).stdout.split()
            if set(archs_out) != {"x86_64", "arm64"}:
                raise RuntimeError("universal dylib archs mismatch: " + " ".join(archs_out))
            os.replace(str(tmp_uni), str(out_lib))
            run_cmd(["codesign", "--force", "--sign", "-", str(out_lib)])
        finally:
            for tmp_p in (tmp_x86, tmp_arm, tmp_uni):
                if tmp_p.exists():
                    tmp_p.unlink()
    else:
        cmd = common + ["-shared", "-static-libgcc", src_arg, "-o", str(out_lib)]
        run_cmd(cmd)

    data = out_lib.read_bytes()
    sha = hashlib.sha256(data).hexdigest()
    lib_name = "arksylab_kdf_" + sha[:12] + ext
    hashed_lib = out_dir / lib_name
    if out_lib.name != lib_name:
        os.replace(str(out_lib), str(hashed_lib))
    # Remove stale helper binaries from earlier builds so artifact folders contain one pair.
    for entry in out_dir.iterdir():
        if entry.is_file() and entry.name != lib_name and re.match(r"^arksylab_kdf.*\.(so|dylib|dll)$", entry.name):
            entry.unlink()
    manifest = (
        'return { ["abi"]="lua5.1", ["file"]=%s, ["sha256"]=%s, ["size"]=%d, ["version"]="1.0.0" }\n'
        % (json.dumps(lib_name), json.dumps(sha), len(data))
    )
    out_manifest = out_dir / "manifest.lua"
    out_manifest.write_text(manifest, encoding="ascii")
    return hashed_lib, out_manifest


def build_test_lua(root=ROOT, plat=None):
    root = Path(root)
    plat = plat or current_platform()
    lua_src = ensure_lua_source(root)
    out_dir = root / "build" / "lua515"
    out_dir.mkdir(parents=True, exist_ok=True)
    exe_name = "lua.exe" if plat == "windows" else "lua"
    out_bin = out_dir / exe_name
    cc = pick_compiler(plat)
    sources = sorted(
        str(p) for p in lua_src.glob("*.c") if p.name != "luac.c"
    )
    if plat == "linux":
        cmd = [cc, "-O2", "-DLUA_USE_POSIX", "-DLUA_USE_DLOPEN", "-Wl,-E", "-static-libgcc"] + sources + ["-o", str(out_bin), "-lm", "-ldl"]
        run_cmd(cmd)
    elif plat == "macos":
        cmd = [cc, "-O2", "-DLUA_USE_POSIX", "-DLUA_USE_DLOPEN"] + sources + ["-o", str(out_bin), "-lm"]
        run_cmd(cmd)
    else:
        # Lua 5.1 pitfall: lua.c must be compiled WITHOUT LUA_BUILD_AS_DLL, otherwise
        # its lua.h declarations use __declspec(dllimport) (__imp_lua_*) instead of
        # linking against the library objects compiled with dllexport.
        obj_dir = out_dir / "obj_win"
        if obj_dir.exists():
            shutil.rmtree(obj_dir)
        obj_dir.mkdir(parents=True)
        objects = []
        for src_file in sources:
            if src_file.endswith(os.sep + "lua.c") or Path(src_file).name == "lua.c":
                continue
            obj_path = obj_dir / (Path(src_file).stem + ".o")
            run_cmd([cc, "-O2", "-DLUA_BUILD_AS_DLL", "-I" + str(lua_src), "-c", src_file, "-o", str(obj_path)])
            objects.append(str(obj_path))
        main_obj = obj_dir / "lua_main.o"
        run_cmd([cc, "-O2", "-I" + str(lua_src), "-c", str(lua_src / "lua.c"), "-o", str(main_obj)])
        run_cmd([cc, "-O2", "-static-libgcc", "-Wl,--export-all-symbols"] + objects + [str(main_obj), "-o", str(out_bin), "-lm"])
    run_cmd([str(out_bin), "-v"])
    return out_bin


def main(argv=None):
    parser = argparse.ArgumentParser(description="Build native arksylab_kdf helper.")
    parser.add_argument("--platform", default=None, help="linux, macos or windows (default: current OS)")
    parser.add_argument("--with-lua", action="store_true", help="also build standalone Lua 5.1.5 test interpreter")
    parser.add_argument("--lib-only", action="store_true", help="only build native library and manifest")
    args = parser.parse_args(argv)

    lib_path, manifest_path = build_native_lib(ROOT, args.platform)
    print("Built native library: %s" % lib_path.relative_to(ROOT).as_posix())
    print("Wrote manifest: %s" % manifest_path.relative_to(ROOT).as_posix())
    if args.with_lua and not args.lib_only:
        bin_path = build_test_lua(ROOT, args.platform or current_platform())
        print("Built Lua 5.1.5 interpreter: %s" % bin_path.relative_to(ROOT).as_posix())
    return 0


if __name__ == "__main__":
    sys.exit(main())
