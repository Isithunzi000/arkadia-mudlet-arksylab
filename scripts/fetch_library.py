"""Fetch and verify the pinned arksylab-js source tarball into vendor_cache.

- Pin comes from LIBRARY-PIN.json (tag v1.3.0, commit SHA and tarball SHA-256).
- Network download never sends credentials (public codeload URL only).
- Cache hit with valid marker is idempotent and performs zero network calls.
- Tarball SHA-256 and package version are verified before atomic directory swap.
"""
import hashlib
import io
import json
import os
import shutil
import sys
import tarfile
import urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CACHE_REL = os.path.join("vendor_cache", "arksylab-js")
MARKER_NAME = ".verified.json"


def load_pin(root=ROOT):
    with open(os.path.join(root, "LIBRARY-PIN.json"), "r", encoding="utf-8") as f:
        return json.load(f)


def default_downloader(url):
    req = urllib.request.Request(url, headers={"User-Agent": "arksylab-pin-fetcher"})
    with urllib.request.urlopen(req, timeout=60) as resp:
        return resp.read()


def _expected_marker(pin):
    return {
        "tag": pin["tag"],
        "commitSha": pin["commitSha"],
        "tarballSha256": pin["tarballSha256"],
    }


def _is_cached_ok(cache_dir, pin):
    marker_path = os.path.join(cache_dir, MARKER_NAME)
    if not os.path.isfile(marker_path):
        return False
    try:
        with open(marker_path, "r", encoding="utf-8") as f:
            marker = json.load(f)
    except (OSError, ValueError):
        return False
    if marker != _expected_marker(pin):
        return False
    return os.path.isfile(
        os.path.join(cache_dir, "packages", "arksylab-js", "src", "syllables.js")
    )


def load_library(root=ROOT, downloader=None):
    """Return path to verified extracted library source, fetching only when needed."""
    pin = load_pin(root)
    cache_dir = os.path.join(root, CACHE_REL)
    if _is_cached_ok(cache_dir, pin):
        return cache_dir

    if downloader is None:
        downloader = default_downloader
    raw = downloader(pin["tarballUrl"])
    if not isinstance(raw, (bytes, bytearray)):
        raise ValueError("downloader must return bytes")
    raw = bytes(raw)
    digest = hashlib.sha256(raw).hexdigest()
    if digest != pin["tarballSha256"]:
        raise ValueError("tarball sha256 mismatch: %s != %s" % (digest, pin["tarballSha256"]))

    vendor_dir = os.path.join(root, "vendor_cache")
    os.makedirs(vendor_dir, exist_ok=True)
    pid_tag = "%d" % os.getpid()
    tmp_unpack = os.path.join(vendor_dir, ".unpack-" + pid_tag)
    tmp_dest = os.path.join(vendor_dir, ".cache-" + pid_tag)
    old_dir = os.path.join(vendor_dir, ".old-" + pid_tag)
    for path in (tmp_unpack, tmp_dest, old_dir):
        if os.path.exists(path):
            shutil.rmtree(path)

    try:
        os.makedirs(tmp_unpack, exist_ok=True)
        with tarfile.open(fileobj=io.BytesIO(raw), mode="r:gz") as tf:
            tf.extractall(path=tmp_unpack, filter="data")
        entries = os.listdir(tmp_unpack)
        if len(entries) != 1:
            raise ValueError("expected single top-level directory in tarball")
        src_root = os.path.join(tmp_unpack, entries[0])
        if not os.path.isdir(src_root):
            raise ValueError("tarball root entry is not a directory")
        with open(os.path.join(src_root, "package.json"), "r", encoding="utf-8") as f:
            pkg = json.load(f)
        expected_version = pin["tag"].lstrip("v")
        if pkg.get("version") != expected_version:
            raise ValueError("package version %r != %r" % (pkg.get("version"), expected_version))

        os.rename(src_root, tmp_dest)
        with open(os.path.join(tmp_dest, MARKER_NAME), "w", encoding="utf-8") as f:
            json.dump(_expected_marker(pin), f, sort_keys=True)
            f.write("\n")

        if os.path.exists(cache_dir):
            os.rename(cache_dir, old_dir)
        os.rename(tmp_dest, cache_dir)
        if os.path.exists(old_dir):
            shutil.rmtree(old_dir)
        return cache_dir
    finally:
        for path in (tmp_unpack, tmp_dest, old_dir):
            if os.path.exists(path):
                if os.path.isdir(path):
                    shutil.rmtree(path)
                else:
                    os.remove(path)


def main(argv=None):
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    if argv is None:
        argv = sys.argv[1:]
    if argv:
        root = os.path.abspath(argv[0])
    path = load_library(root)
    print("Pinned library ready: %s" % os.path.relpath(path, root).replace(os.sep, "/"))
    return 0


if __name__ == "__main__":
    sys.exit(main())
