# platform: host-agnostic
"""Verify the complete input set before unpacking into a private staging tree."""
import hashlib
import os
import platform
import plistlib
from pathlib import Path
import re
import shutil
import stat
import subprocess
import sys
import tarfile
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parents[1]
SHIPYARD = Path(os.environ["SHIPYARD"]).resolve()
CACHE = Path(os.environ.get("PASEO_INPUT_CACHE", "~/Library/Caches/mavericks-paseo")).expanduser().resolve()
VERSION = r"[0-9]+\.[0-9]+\.[0-9]+"
PORT = VERSION + r"-mavericks\.[0-9]+"
SHA = r"[a-f0-9]{64}"


def pins(component, **fields):
    fields["SHA256"] = SHA
    lines = (ROOT / "components" / component / "version").read_text().splitlines()
    values = dict(line.split("=", 1) for line in lines)
    if (len(lines) != len(fields) or values.keys() != fields.keys() or
            any(not re.fullmatch(pattern, values[key]) for key, pattern in fields.items())):
        sys.exit(f"{component}: incomplete or invalid pins")
    return values


def fetch(work, name, url, sha):
    path = CACHE / name
    if path.is_symlink():
        sys.exit(f"unsafe cache entry {path}")
    subprocess.run(["sh", "-ec", '. "$SHIPYARD/mavericks_fetch.sh"; shipyard_fetch_verified "$@"',
                    "fetch", url, sha, str(CACHE), name], check=True)
    # spec: a second build can replace the cache between verification and extraction.
    snapshot = work / name
    digest = hashlib.sha256()
    with path.open("rb") as src, snapshot.open("xb") as dest:
        for chunk in iter(lambda: src.read(1024 * 1024), b""):
            digest.update(chunk)
            dest.write(chunk)
    if digest.hexdigest() != sha:
        sys.exit(f"{name}: cache changed after verification")
    print(sha, name, flush=True)
    return snapshot


def safe_path(name):
    return (not any(c in name for c in "\\\0:") and
            all(part not in ("", ".", "..") for part in name.split("/")))


def check_zip(archive):
    links = {}
    names = set()
    for entry in archive.infolist():
        name = entry.orig_filename.removesuffix("/")
        mode = entry.external_attr >> 16
        if (not safe_path(name) or name.split("/")[0] != "Paseo.app" or name in names
                or stat.S_IFMT(mode) not in (0, stat.S_IFREG, stat.S_IFDIR, stat.S_IFLNK)):
            sys.exit(f"unsafe ZIP name {name!r}")
        names.add(name)
        if stat.S_ISLNK(mode):
            target = archive.read(entry).decode()
            if not safe_path(target) or name == "Paseo.app":
                sys.exit(f"unsafe ZIP link {name!r}")
            links[name] = target
    if not names or any(str(p) in links for n in names for p in Path(n).parents):
        sys.exit("unsafe ZIP structure")
    return links


def unpack_zip(archive, links, dest):
    for entry in archive.infolist():
        if entry.filename in links:
            continue
        path = dest / entry.filename
        if entry.is_dir():
            path.mkdir(parents=True, exist_ok=True)
        else:
            path.parent.mkdir(parents=True, exist_ok=True)
            with archive.open(entry) as src, path.open("xb") as out:
                shutil.copyfileobj(src, out)
            path.chmod(0o755 if entry.external_attr >> 16 & 0o111 else 0o644)
    for name, target in links.items():
        (dest / name).symlink_to(target)


def package(short, repo, pin, asset, mirror, *, archive_platform=None):
    release = f"Mavergreen/{repo}/releases/download/{pin['VERSION']}"
    url = "https://github.com/" + release
    digest = pin[{None: "SHA256", "macos-universal": "SHA256", "macos-x86_64": "SHA256", "linux-x86_64": "LINUX_SHA256", "macos-arm64": "ARM64_SHA256"}[archive_platform]]
    sums = fetch(mirror.parent, repo + ".sums", url + "/SHA256SUMS", pin["SUMS_SHA256"])
    if [row.split()[0] for row in sums.read_text().splitlines()
            if row.split()[1:] in ([asset], ["*" + asset])] != [digest]:
        sys.exit(f"{asset}: published checksum differs from pin")
    payload = fetch(mirror.parent, asset if archive_platform else short + ".pkg", url + "/" + asset, digest)
    folder = mirror / release
    folder.mkdir(parents=True)
    sums.rename(folder / "SHA256SUMS")
    payload.rename(folder / asset)
    if archive_platform:
        return ["sh", str(SHIPYARD / "fetch_product_tar.sh"), "--platform", archive_platform,
                *(["--thin", "x86_64"] if archive_platform == "macos-universal" else []),
                short, pin["VERSION"]]
    return ["sh", str(SHIPYARD / "fetch_product_pkg.sh"), "--asset", asset, short, pin["VERSION"]]


def openssl_command(pin, mirror):
    asset = "openssl35-" + pin["VERSION"] + "-macos-universal.tar.gz"
    return package("openssl35", "openssl-35", pin, asset, mirror, archive_platform="macos-universal")


def libcxx_command(pin, mirror):
    asset = "libcxx22-" + pin["VERSION"] + "-macos-x86_64.tar.gz"
    return package("libcxx22", "clang-22", pin, asset, mirror, archive_platform="macos-x86_64")


def build_machine(host, machine):
    if host == "darwin" and machine == "x86_64":
        probe = subprocess.run(["/usr/sbin/sysctl", "-n", "hw.optional.arm64"],
                               capture_output=True, text=True)
        if probe.stdout.strip() == "1":
            return "arm64"
    return machine


def go_command(go, mirror, host, machine):
    archive_platform = {("linux", "x86_64"): "linux-x86_64",
                        ("darwin", "arm64"): "macos-arm64"}.get((host, machine))
    if archive_platform:
        asset = f"go126-cross-{go['VERSION']}-{archive_platform}.tar.gz"
        return package("go126-cross", "golang-126", go, asset, mirror, archive_platform=archive_platform)
    if host == "darwin" and machine == "x86_64":
        asset = "golang-" + go["VERSION"].replace("-mavericks", "-native-mavericks") + ".pkg"
        return package("go126", "golang-126", go, asset, mirror)
    sys.exit(f"unsupported Go build host {host}/{machine}")


def prepare_pty(stage):
    # Drop unused availability declarations. Create the session in the helper
    # before opening the slave, so spawning needs no private flag value.
    folder = stage / "node-pty/src/unix"
    pty = folder / "pty.cc"
    helper = folder / "spawn-helper.cc"
    source = pty.read_text()
    source = source.replace("#include <os/availability.h>\n", "")
    source = re.sub(r"/\* macOS 10\.14 back.*?#endif\n", "", source, count=1, flags=re.S)
    source = re.sub(r'extern "C" \{\n// Changes the current thread.*?\n\}\n', "",
                    source, count=1, flags=re.S)
    source = source.replace("POSIX_SPAWN_SETSIGMASK |\n              POSIX_SPAWN_SETSID;",
                            "POSIX_SPAWN_SETSIGMASK;")
    spawn = helper.read_text().replace("  char *slave_path =",
                                       "  if (setsid() == -1) _exit(1);\n  char *slave_path =")
    if ("API_AVAILABLE" in source or "POSIX_SPAWN_SETSID" in source or
            "POSIX_SPAWN_SETSIGMASK;" not in source or spawn.count("setsid()") != 1):
        sys.exit("unexpected node-pty source")
    pty.write_text(source)
    helper.write_text(spawn)


def prepare(stage, work):
    version = (ROOT / "UPSTREAM_VERSION").read_text().strip()
    if not re.fullmatch(VERSION, version):
        sys.exit("invalid UPSTREAM_VERSION")
    paseo = pins("paseo")
    converter = pins("electron-converter", DIGEST=r"[0-9a-f]{40}")
    esbuild = pins("esbuild", VERSION=VERSION, SYS_VERSION=r"v0\.0\.0-[0-9]{14}-[a-f0-9]{12}",
                   SYS_INFO_SHA256=SHA, SYS_MOD_SHA256=SHA, SYS_ZIP_SHA256=SHA)
    pty = pins("node-pty", VERSION=VERSION + r"-beta\.[0-9]+", ADDON_VERSION=VERSION, ADDON_SHA256=SHA)
    node = pins("node24", VERSION=PORT, SUMS_SHA256=SHA, LICENSE_SHA256=SHA)
    go = pins("go126", VERSION=PORT, SUMS_SHA256=SHA, LINUX_SHA256=SHA, ARM64_SHA256=SHA)
    ssl = pins("openssl35", VERSION=PORT, SUMS_SHA256=SHA, LICENSE_SHA256=SHA)
    cxx = pins("libcxx22", VERSION=PORT, SUMS_SHA256=SHA, LICENSE_SHA256=SHA)
    url = f"https://github.com/getpaseo/paseo/releases/download/v{version}/Paseo-{version}-x64.zip"
    with zipfile.ZipFile(fetch(work, "Paseo.zip", url, paseo["SHA256"])) as archive:
        links = check_zip(archive)
        info = "Paseo.app/Contents/Info.plist"
        if info not in archive.namelist() or info in links or (
                plistlib.loads(archive.read(info)).get("CFBundleShortVersionString") != version):
            sys.exit("Paseo bundled version differs from UPSTREAM_VERSION")
        base = "https://codeload.github.com/"
        rev = converter["DIGEST"]
        ev = esbuild["VERSION"]
        sources = [
            (fetch(work, "converter.tar.gz", base + "Wowfunhappy/Electron-Converter/tar.gz/" + rev,
                   converter["SHA256"]), "Electron-Converter-" + rev, "converter"),
            (fetch(work, "esbuild.tar.gz", base + "evanw/esbuild/tar.gz/refs/tags/v" + ev,
                   esbuild["SHA256"]), "esbuild-" + ev, "esbuild"),
        ]
        for name, prefix in [("node-pty", ""), ("node-addon-api", "ADDON_")]:
            filename = name + "-" + pty[prefix + "VERSION"] + ".tgz"
            url = f"https://registry.npmjs.org/{name}/-/{filename}"
            sources.append((fetch(work, filename, url, pty[prefix + "SHA256"]), "package", name))
        for ext in ("info", "mod", "zip"):
            key = "golang.org/x/sys/@v/" + esbuild["SYS_VERSION"] + "." + ext
            path = fetch(work, "sys." + ext, "https://proxy.golang.org/" + key,
                         esbuild["SYS_" + ext.upper() + "_SHA256"])
            dest = stage / "goproxy" / key
            dest.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(path, dest)
        mirror = work / "mirror"
        node_cmd = package("node24", "nodejs-24", node, "nodejs-" + node["VERSION"] + ".pkg", mirror)
        go_cmd = go_command(go, mirror, sys.platform, build_machine(sys.platform, platform.machine()))
        ssl_cmd = openssl_command(ssl, mirror)
        cxx_cmd = libcxx_command(cxx, mirror)
        notices = stage / "notices"
        notices.mkdir()
        for name, pin, template in [
            ("node24", node, "nodejs/node/v{}/LICENSE"),
            ("openssl35", ssl, "openssl/openssl/openssl-{}/LICENSE.txt"),
            ("libcxx22", cxx, "llvm/llvm-project/llvmorg-{}/libcxx/LICENSE.TXT"),
        ]:
            upstream = pin["VERSION"].split("-")[0]
            url = "https://raw.githubusercontent.com/" + template.format(upstream)
            fetch(work, name + "-" + upstream + ".txt", url, pin["LICENSE_SHA256"]).rename(
                notices / (name + ".txt"))

        unpack_zip(archive, links, stage / "upstream")
    for source, root, name in sources:
        with tarfile.open(source) as tar:
            tar.extractall(work / name, filter="data")
        (work / name / root).rename(stage / name)
    prepare_pty(stage)
    env = dict(os.environ, MAVERGREEN_RELEASES=mirror.as_uri(), MAVERGREEN_PKG_CACHE=str(work / "pkg"),
               MAVERGREEN_TAR_CACHE=str(work / "tar"))
    for cmd, name in [(node_cmd, "node24"), (go_cmd, "go126"), (ssl_cmd, "openssl35"),
                      (cxx_cmd, "libcxx22")]:
        subprocess.run(cmd + [str(stage / name)], env=env, check=True)


def main():
    if len(sys.argv) != 2 or not sys.argv[1]:
        sys.exit("usage: fetch-inputs.sh DIR")
    out = Path(sys.argv[1]).absolute()
    marker = out / ".paseo-inputs"
    def check_output():
        if out.is_symlink() or (out.exists() and (marker.is_symlink() or not marker.is_file())):
            sys.exit(f"refusing to replace {out}")
        return out.stat() if out.exists() else None
    original = check_output()
    out.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=out.parent) as tmp:
        work = Path(tmp)
        stage = work / "inputs"
        prepare(stage, work)
        (stage / ".paseo-inputs").touch()
        if check_output() != original:
            sys.exit(f"output changed during fetch: {out}")
        backup = None
        if original:
            backup = Path(tempfile.mkdtemp(dir=out.parent, prefix=".previous-"))
            out.rename(backup / "inputs")
        try:
            stage.rename(out)
        except OSError:
            if backup:
                (backup / "inputs").rename(out)
                backup.rmdir()
            raise
        if backup:
            shutil.rmtree(backup)


if __name__ == "__main__":
    try:
        main()
    except (subprocess.CalledProcessError, ValueError, OSError, zipfile.BadZipFile, tarfile.TarError) as exc:
        sys.exit(f"fetch-inputs: {exc}")
