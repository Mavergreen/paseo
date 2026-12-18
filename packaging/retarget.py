# platform: host-agnostic
import json
from pathlib import Path
import plistlib
import sys

path = Path(sys.argv[1])
info = plistlib.loads(path.read_bytes())
if info.get("CFBundleExecutable") != "Paseo" or info.get("CFBundleIdentifier") != "sh.paseo.desktop":
    sys.exit("Unexpected Paseo bundle identity")
if "EHRequiredWebKitVersion" in info:
    sys.exit("Unexpected WebKit version requirement")

changes = []
for key, value in (
    ("LSMinimumSystemVersion", "10.9"),
    ("CFBundleIdentifier", "dev.mavergreen.paseo"),
    ("CFBundleName", "Mavericks Paseo"),
    ("CFBundleDisplayName", "Mavericks Paseo"),
):
    changes.append(f"{key} {info[key]} -> {value}")
    info[key] = value
if "ElectronAsarIntegrity" in info:
    del info["ElectronAsarIntegrity"]
    changes.append("removed ElectronAsarIntegrity")

path.write_bytes(plistlib.dumps(info, sort_keys=False).replace(
    b'<plist ', b'<!-- Modified by Mavergreen for Mavericks. -->\n<plist ', 1))
print(json.dumps(changes))
