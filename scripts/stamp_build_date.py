#!/usr/bin/env python3
"""Build date stamp writer for src/arksylab/build.lua (DD-MM-YYYY, idempotent same day)."""
import argparse
import os
import re
from datetime import date

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

TARGETS = [
    ("src/arksylab/build.lua",
     re.compile(r'local ARKSYLAB_BUILD\s+= "\d{2}-\d{2}-\d{4}"'),
     'local ARKSYLAB_BUILD   = "%s"'),
]


def stamp_file(root, rel, rx, template, today=None):
    path = os.path.join(root, rel)
    if not os.path.isfile(path):
        raise SystemExit("ERROR: missing target file " + path)
    day = today or date.today().strftime("%d-%m-%Y")
    with open(path, encoding="ascii", newline="") as f:
        text = f.read()
    hits = rx.findall(text)
    if len(hits) != 1:
        raise SystemExit("ERROR: stamp pattern in %s matched %d times (expected 1)" % (rel, len(hits)))
    new_line = template % day
    if hits[0] == new_line:
        print("unchanged: %s (already %s)" % (rel, day))
        return False
    new_text = text.replace(hits[0], new_line, 1)
    with open(path, "w", encoding="ascii", newline="\n") as f:
        f.write(new_text)
    print("stamp: %s -> %s" % (hits[0], new_line))
    return True


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--root", default=HERE)
    args = parser.parse_args()
    changed = sum(1 for t in TARGETS if stamp_file(args.root, *t))
    print("done: changed %d file(s)" % changed)


if __name__ == "__main__":
    main()
