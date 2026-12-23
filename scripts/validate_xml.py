#!/usr/bin/env python3
"""XML well-formedness gate for generated Mudlet package XML (minidom/expat)."""
import os
import sys
import xml.dom.minidom
from xml.parsers.expat import ExpatError

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DEFAULT_XML = os.path.join(ROOT, "dist", "arkadia_mudlet_arksylab.xml")


def validate_xml_bytes(xml_bytes, label):
    try:
        xml.dom.minidom.parseString(xml_bytes)
    except ExpatError as e:
        raise SystemExit(
            "ERROR: %s is not well-formed XML (line %d, column %d): %s"
            % (label, e.lineno, e.offset, e)
        )


def main():
    path = sys.argv[1] if len(sys.argv) > 1 else DEFAULT_XML
    if len(sys.argv) > 2 or not os.path.isfile(path):
        raise SystemExit("Usage: python3 scripts/validate_xml.py [file.xml] (run build_xml.py first)")
    with open(path, "rb") as f:
        data = f.read()
    validate_xml_bytes(data, os.path.basename(path))
    print("XML OK: " + os.path.basename(path))


if __name__ == "__main__":
    main()
