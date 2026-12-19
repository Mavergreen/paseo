#!/bin/sh
# platform: host-agnostic
set -eu
cd "$(dirname "$0")/.."
python3 -I - <<'PY'
import base64
import hashlib
import io
import json
from pathlib import Path
from runpy import run_path
import tarfile
import tempfile
import zipfile

helper = run_path("build/pin-paseo.py")
pin = helper["pin"]
version = "1.2.3"
digest = "a" * 64
mac = {"name": "Paseo-1.2.3-x64.zip", "digest": "sha256:" + digest}
setup = {"name": "Paseo-Setup-1.2.3-x64.zip", "digest": "sha256:" + "b" * 64}
release = dict(tag_name="v" + version, draft=False, prerelease=False, assets=[setup, mac])
assert pin(version, release) == digest

def expect_error(fn, *args, **kwargs):
    try:
        fn(*args, **kwargs)
    except ValueError:
        return
    raise AssertionError(f"expected ValueError from {fn.__name__}")

for changes in [
    {"draft": True},
    {"prerelease": True},
    {"tag_name": "v1.2.4"},
    {"assets": [setup]},
    {"assets": [mac, mac]},
]:
    expect_error(pin, version, {**release, **changes})
for bad in [None, digest, "sha256:" + digest + "\nother=value", "sha256:" + "g" * 64]:
    expect_error(pin, version, {**release, "assets": [dict(mac, digest=bad)]})

# Mavergreen release cross-check (SHA256SUMS + GitHub asset digest)
asset_name = "openssl35-3.5.10-mavericks.15-macos-universal.tar.gz"
asset_sha = "1" * 64
sums_text = f"{asset_sha}  {asset_name}\n".encode()
sums_sha = hashlib.sha256(sums_text).hexdigest()
mg_rel = {
    "tag_name": "3.5.10-mavericks.15",
    "draft": False,
    "prerelease": False,
    "assets": [
        {"name": "SHA256SUMS", "digest": "sha256:" + sums_sha},
        {"name": asset_name, "digest": "sha256:" + asset_sha},
    ],
}
assert helper["pin_mavergreen_release"](
    "openssl-35", "3.5.10-mavericks.15", mg_rel, sums_text, {"SHA256": asset_name}
) == {"SUMS_SHA256": sums_sha, "SHA256": asset_sha}

expect_error(helper["pin_mavergreen_release"], "openssl-35", "3.5.10-mavericks.15", mg_rel, b"tampered", {"SHA256": asset_name})
expect_error(helper["pin_mavergreen_release"], "openssl-35", "3.5.10-mavericks.15", {**mg_rel, "draft": True}, sums_text, {"SHA256": asset_name})
expect_error(helper["pin_mavergreen_release"], "openssl-35", "3.5.10-mavericks.15", {**mg_rel, "prerelease": True}, sums_text, {"SHA256": asset_name})
expect_error(helper["pin_mavergreen_release"], "openssl-35", "3.5.10-mavericks.16", mg_rel, sums_text, {"SHA256": asset_name})
dup_sums = sums_text + sums_text
expect_error(helper["lookup_sum"], dup_sums.decode(), asset_name)
expect_error(helper["lookup_sum"], f"{asset_sha}  **{asset_name}\n", asset_name)

# npm integrity verification + beta ordering
assert helper["parse_beta"]("1.2.0-beta.10") > helper["parse_beta"]("1.2.0-beta.9")
tgz = b"fake-tarball-bytes"
sha512 = "sha512-" + base64.b64encode(hashlib.sha512(tgz).digest()).decode("ascii")
meta = {
    "version": "8.9.2",
    "dist": {
        "tarball": "https://registry.npmjs.org/node-addon-api/-/node-addon-api-8.9.2.tgz",
        "integrity": sha512,
    },
}
assert helper["pin_npm"]("node-addon-api", "8.9.2", meta, tgz) == hashlib.sha256(tgz).hexdigest()
expect_error(helper["pin_npm"], "node-addon-api", "8.9.2", meta, b"wrong")
expect_error(helper["pin_npm"], "node-addon-api", "8.9.3", meta, tgz)
expect_error(helper["pin_npm"], "node-addon-api", "8.9.2", {**meta, "dist": {**meta["dist"], "integrity": "sha1-abc"}}, tgz)

# esbuild go.mod / go.sum parsing + Go dirhash h1 + .info verification
sys_ver = "v0.0.0-20220715151400-c0bba94af5f8"
mod_bytes = b"module golang.org/x/sys\n"
mod_h1 = helper["go_dirhash_h1"]([("go.mod", mod_bytes)])
zbuf = io.BytesIO()
with zipfile.ZipFile(zbuf, "w") as zf:
    zf.writestr("golang.org/x/sys@v0.0.0/doc.go", b"package sys\n")
zip_bytes = zbuf.getvalue()
zip_h1 = helper["go_dirhash_h1"]([("golang.org/x/sys@v0.0.0/doc.go", b"package sys\n")])
helper["verify_go_zip_h1"](zip_bytes, zip_h1)
expect_error(helper["verify_go_zip_h1"], zip_bytes, "h1:wrong")
helper["verify_go_info"](json.dumps({"Version": sys_ver}).encode(), sys_ver)
expect_error(helper["verify_go_info"], json.dumps({"Version": "v0.0.0-wrong"}).encode(), sys_ver)

tbuf = io.BytesIO()
with tarfile.open(fileobj=tbuf, mode="w:gz") as tf:
    for rel_name, payload in [
        ("esbuild-0.28.2/go.mod", f"module github.com/evanw/esbuild\nrequire golang.org/x/sys {sys_ver}\n".encode()),
        ("esbuild-0.28.2/go.sum", f"golang.org/x/sys {sys_ver} {zip_h1}\ngolang.org/x/sys {sys_ver}/go.mod {mod_h1}\n".encode()),
    ]:
        ti = tarfile.TarInfo(rel_name)
        ti.size = len(payload)
        tf.addfile(ti, io.BytesIO(payload))
assert helper["parse_esbuild_sys"](tbuf.getvalue(), "0.28.2") == (sys_ver, zip_h1, mod_h1)

# electron-converter tarball validation
rev = "5" * 40
cbuf = io.BytesIO()
with tarfile.open(fileobj=cbuf, mode="w:gz") as tf:
    ti = tarfile.TarInfo(f"Electron-Converter-{rev}/README.md")
    ti.size = 2
    tf.addfile(ti, io.BytesIO(b"ok"))
helper["verify_converter_tarball"](cbuf.getvalue(), rev)
bad_cbuf = io.BytesIO()
with tarfile.open(fileobj=bad_cbuf, mode="w:gz") as tf:
    ti = tarfile.TarInfo("wrong-root/README.md")
    ti.size = 2
    tf.addfile(ti, io.BytesIO(b"no"))
expect_error(helper["verify_converter_tarball"], bad_cbuf.getvalue(), rev)

# --apply scoping and validation
with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)
    p = root / "components/node-pty/version"
    p.parent.mkdir(parents=True)
    p.write_text(
        f"VERSION=1.2.0-beta.19\nSHA256={'0'*64}\nADDON_VERSION=7.1.1\nADDON_SHA256={'1'*64}\n"
    )
    allowed = {"components/node-pty/version": {"SHA256"}}
    payload = {
        "components/node-pty/version": {
            "VERSION": "1.2.0-beta.19",
            "SHA256": "2" * 64,
            "ADDON_VERSION": "7.1.1",
            "ADDON_SHA256": "1" * 64,
        }
    }
    assert helper["apply_updates"](json.dumps(payload), root, allowed=allowed) == ["components/node-pty/version"]
    assert helper["apply_updates"](json.dumps(payload), root, allowed=allowed) == []
    assert f"SHA256={'2'*64}\n" in p.read_text()

    for bad_payload in [
        {},
        {"components/node-pty/version": {"VERSION": "1.2.0-beta.20", "SHA256": "2"*64, "ADDON_VERSION": "7.1.1", "ADDON_SHA256": "1"*64}},
        {"components/node-pty/version": {"VERSION": "1.2.0-beta.19", "SHA256": "2"*64, "ADDON_VERSION": "7.1.1", "ADDON_SHA256": "3"*64}},
        {"components/paseo/version": {"SHA256": "2"*64}},
        {"UPSTREAM_VERSION": {"SHA256": "2"*64}},
        {"components/node-pty/version": {"VERSION": "1.2.0-beta.19", "SHA256": "not-hex", "ADDON_VERSION": "7.1.1", "ADDON_SHA256": "1"*64}},
    ]:
        expect_error(helper["apply_updates"], json.dumps(bad_payload), root, allowed=allowed)
PY
