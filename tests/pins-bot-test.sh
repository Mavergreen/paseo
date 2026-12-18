#!/bin/sh
# platform: host-agnostic
set -eu
cd "$(dirname "$0")/.."
python3 -I - <<'PY'
from contextlib import redirect_stdout
from io import StringIO
import json
from runpy import run_path
from unittest.mock import patch

helper = run_path("build/pin-paseo.py")
pin = helper["pin"]
version = "1.2.3"
digest = "a" * 64
mac = {"name": "Paseo-1.2.3-x64.zip", "digest": "sha256:" + digest}
setup = {"name": "Paseo-Setup-1.2.3-x64.zip", "digest": "sha256:" + "b" * 64}
release = dict(tag_name="v" + version, draft=False, prerelease=False, assets=[setup, mac])
assert pin(version, release) == digest

def reject(**changes):
    try:
        pin(version, {**release, **changes})
    except ValueError:
        return
    raise AssertionError(changes)

reject(draft=True)
reject(prerelease=True)
reject(tag_name="v1.2.4")
reject(assets=[setup])
reject(assets=[mac, mac])
for bad in [None, digest, "sha256:" + digest + "\nother=value", "sha256:" + "g" * 64]:
    reject(assets=[dict(mac, digest=bad)])

def output(head, base, old):
    stdout = StringIO()
    with patch("subprocess.check_output", side_effect=[head, base, json.dumps(release), old]) as call:
        with redirect_stdout(stdout):
            helper["main"]()
        if head == base:
            assert call.call_count == 2
    return stdout.getvalue()

assert output(version, version, "") == ""
assert output(version, "1.2.2", "SHA256=" + digest + "\n") == ""
assert output(version, "1.2.2", "SHA256=" + "c" * 64 + "\n") == digest + "\n"
for bad in ["1.2.1", "1.2.4/../test"]:
    try:
        output(bad, "1.2.2", "")
    except ValueError:
        continue
    raise AssertionError(bad)
PY
