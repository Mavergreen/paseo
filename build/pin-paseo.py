# platform: host-agnostic
"""Resolve Renovate version bumps to verified component digests and apply them."""
import base64
import hashlib
import io
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tarfile
import urllib.request
import zipfile

VERSION = r"[0-9]+\.[0-9]+\.[0-9]+"
PORT = VERSION + r"-mavericks\.[0-9]+"
SHA = r"[a-f0-9]{64}"
COMMIT = r"[0-9a-f]{40}"
SYS_VER = r"v0\.0\.0-[0-9]{14}-[a-f0-9]{12}"
BETA = VERSION + r"-beta\.[0-9]+"

SCHEMAS = {
    "components/paseo/version": (
        [("SHA256", SHA)],
        set(),
    ),
    "components/electron-converter/version": (
        [("DIGEST", COMMIT), ("SHA256", SHA)],
        {"DIGEST"},
    ),
    "components/esbuild/version": (
        [
            ("VERSION", VERSION),
            ("SHA256", SHA),
            ("SYS_VERSION", SYS_VER),
            ("SYS_INFO_SHA256", SHA),
            ("SYS_MOD_SHA256", SHA),
            ("SYS_ZIP_SHA256", SHA),
        ],
        {"VERSION"},
    ),
    "components/go126/version": (
        [
            ("VERSION", PORT),
            ("SHA256", SHA),
            ("SUMS_SHA256", SHA),
            ("LINUX_SHA256", SHA),
            ("ARM64_SHA256", SHA),
        ],
        {"VERSION"},
    ),
    "components/node-pty/version": (
        [
            ("VERSION", BETA),
            ("SHA256", SHA),
            ("ADDON_VERSION", VERSION),
            ("ADDON_SHA256", SHA),
        ],
        {"VERSION", "ADDON_VERSION"},
    ),
    "components/node24/version": (
        [
            ("VERSION", PORT),
            ("SHA256", SHA),
            ("SUMS_SHA256", SHA),
            ("LICENSE_SHA256", SHA),
        ],
        {"VERSION"},
    ),
    "components/openssl35/version": (
        [
            ("VERSION", PORT),
            ("SHA256", SHA),
            ("SUMS_SHA256", SHA),
            ("LICENSE_SHA256", SHA),
        ],
        {"VERSION"},
    ),
    "components/libcxx22/version": (
        [
            ("VERSION", PORT),
            ("SHA256", SHA),
            ("SUMS_SHA256", SHA),
            ("LICENSE_SHA256", SHA),
        ],
        {"VERSION"},
    ),
}


def parse_kv(text, path):
    fields, _ = SCHEMAS[path]
    lines = text.splitlines()
    values = {}
    for line in lines:
        if "=" not in line:
            raise ValueError(f"{path}: malformed line")
        key, val = line.split("=", 1)
        if key in values:
            raise ValueError(f"{path}: duplicate key {key}")
        values[key] = val
    expected = dict(fields)
    if values.keys() != expected.keys():
        raise ValueError(f"{path}: unexpected keys")
    for key, pattern in fields:
        if not re.fullmatch(pattern, values[key]):
            raise ValueError(f"{path}: invalid {key}")
    return values


def format_kv(values, path):
    fields, _ = SCHEMAS[path]
    if values.keys() != {k for k, _ in fields}:
        raise ValueError(f"{path}: unexpected keys")
    out = []
    for key, pattern in fields:
        val = values[key]
        if not isinstance(val, str) or not re.fullmatch(pattern, val):
            raise ValueError(f"{path}: invalid {key}")
        out.append(f"{key}={val}\n")
    return "".join(out)


def parse_semver(ver):
    return tuple(map(int, ver.split(".")))


def parse_port(ver):
    up, rev = ver.split("-mavericks.", 1)
    return parse_semver(up) + (int(rev),)


def parse_beta(ver):
    up, rev = ver.split("-beta.", 1)
    return parse_semver(up) + (int(rev),)


def asset_digest(release, name):
    matches = [a for a in release["assets"] if a["name"] == name]
    if len(matches) != 1:
        raise ValueError(f"expected one asset named {name}")
    digest = matches[0].get("digest")
    if not isinstance(digest, str) or not re.fullmatch(r"sha256:[0-9a-f]{64}", digest):
        raise ValueError(f"missing or invalid SHA256 for {name}")
    return digest[7:]


def pin(version, release):
    if (release["tag_name"] != "v" + version or release["draft"] is not False
            or release["prerelease"] is not False):
        raise ValueError("expected the requested stable release")
    return asset_digest(release, f"Paseo-{version}-x64.zip")


def gh_json(endpoint):
    raw = subprocess.check_output(["gh", "api", endpoint])
    return json.loads(raw)


def fetch_bytes(url):
    req = urllib.request.Request(url, headers={"User-Agent": "mavergreen-pins-bot"})
    with urllib.request.urlopen(req, timeout=120) as resp:
        return resp.read()


def sha256_hex(data):
    return hashlib.sha256(data).hexdigest()


def lookup_sum(sums_text, asset_name):
    matches = []
    for line in sums_text.splitlines():
        parts = line.split()
        if len(parts) == 2 and re.fullmatch(SHA, parts[0]) and parts[1] in (asset_name, "*" + asset_name):
            matches.append(parts[0])
    if len(matches) != 1:
        raise ValueError(f"{asset_name}: expected one SHA256SUMS entry, got {len(matches)}")
    return matches[0]


def pin_mavergreen_release(repo, version, release, sums_bytes, assets):
    if (release["tag_name"] != version or release["draft"] is not False
            or release["prerelease"] is not False):
        raise ValueError(f"{repo}: expected stable release {version}")
    sums_sha = asset_digest(release, "SHA256SUMS")
    if sha256_hex(sums_bytes) != sums_sha:
        raise ValueError(f"{repo}: SHA256SUMS digest mismatch")
    sums_text = sums_bytes.decode("utf-8")
    result = {"SUMS_SHA256": sums_sha}
    for key, asset_name in assets.items():
        gh_sha = asset_digest(release, asset_name)
        if lookup_sum(sums_text, asset_name) != gh_sha:
            raise ValueError(f"{repo}: {asset_name} differs between SHA256SUMS and release")
        result[key] = gh_sha
    return result


def pin_npm(pkg, version, meta, tgz_bytes):
    expected_url = f"https://registry.npmjs.org/{pkg}/-/{pkg}-{version}.tgz"
    dist = meta.get("dist") or {}
    if meta.get("version") != version or dist.get("tarball") != expected_url:
        raise ValueError(f"{pkg}: unexpected npm metadata for {version}")
    integrity = dist.get("integrity", "")
    if not isinstance(integrity, str) or not integrity.startswith("sha512-"):
        raise ValueError(f"{pkg}: missing sha512 integrity for {version}")
    actual_512 = "sha512-" + base64.b64encode(hashlib.sha512(tgz_bytes).digest()).decode("ascii")
    if actual_512 != integrity:
        raise ValueError(f"{pkg}: tarball failed sha512 integrity check")
    return sha256_hex(tgz_bytes)


def go_dirhash_h1(entries):
    h = hashlib.sha256()
    for name, data in sorted(entries, key=lambda item: item[0]):
        h.update(f"{sha256_hex(data)}  {name}\n".encode("utf-8"))
    return "h1:" + base64.b64encode(h.digest()).decode("ascii")


def verify_go_zip_h1(zip_bytes, expected_h1):
    entries = []
    with zipfile.ZipFile(io.BytesIO(zip_bytes)) as zf:
        for info in zf.infolist():
            if info.is_dir():
                continue
            entries.append((info.filename, zf.read(info)))
    if go_dirhash_h1(entries) != expected_h1:
        raise ValueError("golang.org/x/sys zip failed go.sum h1 check")


def verify_go_info(info_bytes, sys_ver):
    info = json.loads(info_bytes.decode("utf-8"))
    if not isinstance(info, dict) or info.get("Version") != sys_ver:
        raise ValueError(f"golang.org/x/sys .info version mismatch for {sys_ver}")


def parse_esbuild_sys(tar_bytes, version):
    prefix = f"esbuild-{version}/"
    go_mod = go_sum = None
    with tarfile.open(fileobj=io.BytesIO(tar_bytes), mode="r:gz") as tf:
        for member in tf.getmembers():
            if member.name == prefix + "go.mod" and member.isfile():
                go_mod = tf.extractfile(member).read().decode("utf-8")
            elif member.name == prefix + "go.sum" and member.isfile():
                go_sum = tf.extractfile(member).read().decode("utf-8")
    if go_mod is None or go_sum is None:
        raise ValueError("esbuild tarball missing go.mod or go.sum")
    m = re.search(r"golang\.org/x/sys\s+(v0\.0\.0-[0-9]{14}-[a-f0-9]{12})\b", go_mod)
    if not m:
        raise ValueError("esbuild go.mod missing golang.org/x/sys pin")
    sys_ver = m.group(1)
    zip_h1 = mod_h1 = None
    for line in go_sum.splitlines():
        parts = line.split()
        if len(parts) == 3 and parts[0] == "golang.org/x/sys":
            if parts[1] == sys_ver:
                zip_h1 = parts[2]
            elif parts[1] == sys_ver + "/go.mod":
                mod_h1 = parts[2]
    if not zip_h1 or not mod_h1:
        raise ValueError(f"esbuild go.sum missing h1 entries for {sys_ver}")
    return sys_ver, zip_h1, mod_h1


def verify_converter_tarball(tar_bytes, rev):
    prefix = f"Electron-Converter-{rev}/"
    seen = 0
    with tarfile.open(fileobj=io.BytesIO(tar_bytes), mode="r:gz") as tf:
        for member in tf.getmembers():
            if member.name == "pax_global_header":
                continue
            if not (member.name == prefix[:-1] or member.name.startswith(prefix)):
                raise ValueError(f"electron-converter tarball has unexpected entry {member.name!r}")
            seen += 1
    if seen == 0:
        raise ValueError("electron-converter tarball is empty")


def git_show(ref, path):
    return subprocess.check_output(["git", "show", f"{ref}:{path}"], text=True)


def merge_base(base_ref="origin/main"):
    return subprocess.check_output(["git", "merge-base", base_ref, "HEAD"], text=True).strip()


def upstream(ref):
    value = git_show(ref, "UPSTREAM_VERSION").strip()
    if not re.fullmatch(VERSION, value):
        raise ValueError("invalid UPSTREAM_VERSION")
    return value


def allowed_mutations(base_ref="origin/main"):
    """Return {path: set_of_mutable_keys} permitted by Renovate's version diff since base."""
    base = merge_base(base_ref)
    allowed = {}

    if upstream("HEAD") != upstream(base):
        allowed["components/paseo/version"] = {"SHA256"}

    for path, extra_keys in [
        ("components/openssl35/version", {"SHA256", "SUMS_SHA256"}),
        ("components/node24/version", {"SHA256", "SUMS_SHA256"}),
        ("components/libcxx22/version", {"SHA256", "SUMS_SHA256"}),
        ("components/go126/version", {"SHA256", "SUMS_SHA256", "LINUX_SHA256", "ARM64_SHA256"}),
    ]:
        h = parse_kv(git_show("HEAD", path), path)
        b = parse_kv(git_show(base, path), path)
        if h["VERSION"] != b["VERSION"]:
            keys = set(extra_keys)
            if "LICENSE_SHA256" in h and h["VERSION"].split("-", 1)[0] != b["VERSION"].split("-", 1)[0]:
                keys.add("LICENSE_SHA256")
            allowed[path] = keys

    pty_path = "components/node-pty/version"
    ph = parse_kv(git_show("HEAD", pty_path), pty_path)
    pb = parse_kv(git_show(base, pty_path), pty_path)
    pty_keys = set()
    if ph["VERSION"] != pb["VERSION"]:
        pty_keys.add("SHA256")
    if ph["ADDON_VERSION"] != pb["ADDON_VERSION"]:
        pty_keys.add("ADDON_SHA256")
    if pty_keys:
        allowed[pty_path] = pty_keys

    es_path = "components/esbuild/version"
    eh = parse_kv(git_show("HEAD", es_path), es_path)
    eb = parse_kv(git_show(base, es_path), es_path)
    if eh["VERSION"] != eb["VERSION"]:
        allowed[es_path] = {"SHA256", "SYS_VERSION", "SYS_INFO_SHA256", "SYS_MOD_SHA256", "SYS_ZIP_SHA256"}

    ec_path = "components/electron-converter/version"
    ch = parse_kv(git_show("HEAD", ec_path), ec_path)
    cb = parse_kv(git_show(base, ec_path), ec_path)
    if ch["DIGEST"] != cb["DIGEST"]:
        allowed[ec_path] = {"SHA256"}

    return allowed


def resolve_all(base_ref="origin/main"):
    base = merge_base(base_ref)
    updates = {}

    # 1. UPSTREAM_VERSION -> components/paseo/version
    ver_head = upstream("HEAD")
    ver_base = upstream(base)
    if ver_head != ver_base:
        if parse_semver(ver_head) <= parse_semver(ver_base):
            raise ValueError("expected a newer Paseo version")
        release = gh_json(f"repos/getpaseo/paseo/releases/tags/v{ver_head}")
        digest = pin(ver_head, release)
        old = parse_kv(git_show("HEAD", "components/paseo/version"), "components/paseo/version")
        if old["SHA256"] != digest:
            updates["components/paseo/version"] = {"SHA256": digest}

    # 2. Mavergreen releases: openssl35, node24, libcxx22, go126
    mg_specs = [
        (
            "components/openssl35/version",
            "openssl-35",
            lambda v: {"SHA256": f"openssl35-{v}-macos-universal.tar.gz"},
            lambda u: f"https://raw.githubusercontent.com/openssl/openssl/openssl-{u}/LICENSE.txt",
        ),
        (
            "components/node24/version",
            "nodejs-24",
            lambda v: {"SHA256": f"nodejs-{v}.pkg"},
            lambda u: f"https://raw.githubusercontent.com/nodejs/node/v{u}/LICENSE",
        ),
        (
            "components/libcxx22/version",
            "clang-22",
            lambda v: {"SHA256": f"libcxx22-{v}-macos-universal.tar.gz"},
            lambda u: f"https://raw.githubusercontent.com/llvm/llvm-project/llvmorg-{u}/libcxx/LICENSE.TXT",
        ),
        (
            "components/go126/version",
            "golang-126",
            lambda v: {
                "SHA256": "golang-" + v.replace("-mavericks", "-native-mavericks") + ".pkg",
                "LINUX_SHA256": f"go126-cross-{v}-linux-x86_64.tar.gz",
                "ARM64_SHA256": f"go126-cross-{v}-macos-arm64.tar.gz",
            },
            None,
        ),
    ]
    for path, repo, asset_fn, license_fn in mg_specs:
        head_kv = parse_kv(git_show("HEAD", path), path)
        base_kv = parse_kv(git_show(base, path), path)
        if head_kv["VERSION"] != base_kv["VERSION"]:
            v = head_kv["VERSION"]
            if parse_port(v) <= parse_port(base_kv["VERSION"]):
                raise ValueError(f"{path}: expected a newer version")
            release = gh_json(f"repos/Mavergreen/{repo}/releases/tags/{v}")
            sums_url = f"https://github.com/Mavergreen/{repo}/releases/download/{v}/SHA256SUMS"
            new_kv = dict(head_kv)
            new_kv.update(pin_mavergreen_release(repo, v, release, fetch_bytes(sums_url), asset_fn(v)))
            if license_fn is not None:
                up_head = v.split("-", 1)[0]
                up_base = base_kv["VERSION"].split("-", 1)[0]
                if up_head != up_base:
                    lic_bytes = fetch_bytes(license_fn(up_head))
                    if not lic_bytes:
                        raise ValueError(f"{path}: empty upstream license")
                    new_kv["LICENSE_SHA256"] = sha256_hex(lic_bytes)
            if new_kv != head_kv:
                updates[path] = new_kv

    # 3. node-pty and node-addon-api (npm)
    pty_path = "components/node-pty/version"
    pty_head = parse_kv(git_show("HEAD", pty_path), pty_path)
    pty_base = parse_kv(git_show(base, pty_path), pty_path)
    pty_new = dict(pty_head)
    for pkg, ver_key, sha_key, parser in [
        ("node-pty", "VERSION", "SHA256", parse_beta),
        ("node-addon-api", "ADDON_VERSION", "ADDON_SHA256", parse_semver),
    ]:
        if pty_head[ver_key] != pty_base[ver_key]:
            v = pty_head[ver_key]
            if parser(v) <= parser(pty_base[ver_key]):
                raise ValueError(f"{pty_path}: expected a newer {pkg} version")
            meta = json.loads(fetch_bytes(f"https://registry.npmjs.org/{pkg}/{v}"))
            tgz = fetch_bytes(f"https://registry.npmjs.org/{pkg}/-/{pkg}-{v}.tgz")
            pty_new[sha_key] = pin_npm(pkg, v, meta, tgz)
    if pty_new != pty_head:
        updates[pty_path] = pty_new

    # 4. esbuild + golang.org/x/sys
    es_path = "components/esbuild/version"
    es_head = parse_kv(git_show("HEAD", es_path), es_path)
    es_base = parse_kv(git_show(base, es_path), es_path)
    if es_head["VERSION"] != es_base["VERSION"]:
        v = es_head["VERSION"]
        tar_bytes = fetch_bytes(f"https://codeload.github.com/evanw/esbuild/tar.gz/refs/tags/v{v}")
        es_new = dict(es_head)
        es_new["SHA256"] = sha256_hex(tar_bytes)
        sys_ver, zip_h1, mod_h1 = parse_esbuild_sys(tar_bytes, v)
        if sys_ver != es_head["SYS_VERSION"]:
            es_new["SYS_VERSION"] = sys_ver
            for ext in ("info", "mod", "zip"):
                raw = fetch_bytes(f"https://proxy.golang.org/golang.org/x/sys/@v/{sys_ver}.{ext}")
                if ext == "info":
                    verify_go_info(raw, sys_ver)
                elif ext == "mod" and go_dirhash_h1([("go.mod", raw)]) != mod_h1:
                    raise ValueError("golang.org/x/sys go.mod failed go.sum h1 check")
                elif ext == "zip":
                    verify_go_zip_h1(raw, zip_h1)
                es_new[f"SYS_{ext.upper()}_SHA256"] = sha256_hex(raw)
        if es_new != es_head:
            updates[es_path] = es_new

    # 5. electron-converter
    ec_path = "components/electron-converter/version"
    ec_head = parse_kv(git_show("HEAD", ec_path), ec_path)
    ec_base = parse_kv(git_show(base, ec_path), ec_path)
    if ec_head["DIGEST"] != ec_base["DIGEST"]:
        rev = ec_head["DIGEST"]
        cmp = gh_json(f"repos/Wowfunhappy/Electron-Converter/compare/{ec_base['DIGEST']}...{rev}")
        if cmp.get("status") != "ahead":
            raise ValueError(f"{ec_path}: commit {rev} is not ahead of base")
        tar_bytes = fetch_bytes(f"https://codeload.github.com/Wowfunhappy/Electron-Converter/tar.gz/{rev}")
        verify_converter_tarball(tar_bytes, rev)
        ec_new = {"DIGEST": rev, "SHA256": sha256_hex(tar_bytes)}
        if ec_new != ec_head:
            updates[ec_path] = ec_new

    return updates


def apply_updates(raw_json, root=Path("."), allowed=None):
    """Validate and write pin updates without making any network calls."""
    data = json.loads(raw_json)
    if not isinstance(data, dict) or not data:
        raise ValueError("expected non-empty JSON object")
    if allowed is None:
        allowed = allowed_mutations()
    changed = []
    for path, new_values in sorted(data.items()):
        if path not in SCHEMAS or path not in allowed or not isinstance(new_values, dict):
            raise ValueError(f"disallowed target {path}")
        target = root / path
        current = parse_kv(target.read_text(), path)
        _, immutable_keys = SCHEMAS[path]
        mutable_keys = allowed[path]
        for key, old_val in current.items():
            if new_values.get(key) != old_val:
                if key in immutable_keys or key not in mutable_keys:
                    raise ValueError(f"{path}: refusing to change {key}")
        rendered = format_kv(new_values, path)
        if rendered != target.read_text():
            target.write_text(rendered)
            changed.append(path)
    return changed


def main():
    if sys.argv[1:] == ["--apply"]:
        raw = os.environ.get("PINS_JSON", "")
        changed = apply_updates(raw)
        for path in changed:
            print(path)
        return
    if sys.argv[1:]:
        raise ValueError("usage: pin-paseo.py [--apply]")
    updates = resolve_all()
    if updates:
        print(json.dumps(updates, sort_keys=True, separators=(",", ":")))


if __name__ == "__main__":
    main()
