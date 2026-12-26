# platform: host-agnostic
"""Hold Paseo's requirements to what the Node it carries was built against."""
import plistlib
from pathlib import Path
import re
import sys

NAME = "packaging/paseo.requires"
# spec: INGREDIENTS.md "Trust" -- Paseo does not consume ca-certs yet.
UNUSED = {"ca-certs"}


def key(version):
    return tuple(map(int, re.fullmatch(r"(\d+)\.(\d+)\.(\d+)-mavericks\.(\d+)", version).groups()))


def check(node_requires, declared, pins):
    node = sorted(r for r in node_requires if r.split(">=")[0] not in UNUSED)
    if sorted(declared) != node:
        sys.exit(f"{NAME} says {' '.join(sorted(declared))}, but the pinned node24 requires {' '.join(node)}: "
                 f"copy node24's lines, and add release-notes/next/requires/<short> for each floor that rose")
    for entry in declared:
        short, floor = entry.split(">=")
        if key(pins[short]) < key(floor):
            sys.exit(f"components/{short}/version pins {pins[short]}, below the {floor} that {NAME} requires")


def main(inputs, root):
    manifest = plistlib.loads((inputs / "node24/mavergreen.plist").read_bytes())
    declared = (root / NAME).read_text().split()
    pins = {}
    for entry in declared:
        short = entry.split(">=")[0]
        text = (root / "components" / short / "version").read_text()
        pins[short] = re.search(r"^VERSION=(\S+)$", text, re.M).group(1)
    check(manifest["requires"], declared, pins)
    print(f"Paseo's floors match the pinned node24's: {' '.join(declared)}")


if __name__ == "__main__":
    main(Path(sys.argv[1]), Path(__file__).resolve().parents[1])
