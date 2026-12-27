#!/bin/sh
# platform: host-agnostic
set -eu
cd "$(dirname "$0")/.."
. build/msc.sh
tmp=$(mktemp -d "${TMPDIR:-/tmp}/paseo-inputs.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/build" "$tmp/bin"
cp build/msc.sh build/fetch-inputs.* "$tmp/build/"
cp -R components UPSTREAM_VERSION "$tmp/"
cd "$tmp"
export PASEO_INPUT_CACHE="$tmp/cache" PATH="$tmp/bin:$PATH"
mkdir cache
printf '#!/bin/sh\ntouch "$PASEO_INPUT_CACHE/network"\nexit 1\n' > bin/curl
chmod +x bin/curl
export SHIPYARD_FETCH_TRIES=1
reject() {
    if sh build/fetch-inputs.sh out >log 2>&1 || ! grep -i "$1" log; then
        cat log >&2
        exit 1
    fi
    test ! -e out && test ! -e cache/network && test ! -e escaped || exit 1
}
mkdir out
ln -s ../UPSTREAM_VERSION out/.paseo-inputs
if sh build/fetch-inputs.sh out >log 2>&1; then exit 1; fi
grep refusing log
test -L out/.paseo-inputs
mv out protected
cp components/go126/version good
echo VERSION=1.0.0-mavericks.1 >components/go126/version
reject 'incomplete'
cp good components/go126/version
cp components/openssl35/version good
echo VERSION=3.5.0-mavericks.1 >components/openssl35/version
reject 'incomplete'
cp good components/openssl35/version
cp components/libcxx22/version good
echo VERSION=22.1.8-mavericks.1 >components/libcxx22/version
reject 'incomplete'
cp good components/libcxx22/version
python3 - <<'HOST'
from pathlib import Path
import runpy
from unittest.mock import patch
module = runpy.run_path("build/fetch-inputs.py")
select = module["go_command"]
go = module["pins"]("go126", VERSION=module["PORT"], SUMS_SHA256=module["SHA"], LINUX_SHA256=module["SHA"],
                    ARM64_SHA256=module["SHA"])
ver = go["VERSION"]
archive = f"go126-cross-{ver}-linux-x86_64.tar.gz"
arm64 = f"go126-cross-{ver}-macos-arm64.tar.gz"
machine = module["build_machine"]
with patch("subprocess.run") as run:
    run.return_value.stdout = "1\n"
    assert machine("darwin", "x86_64") == "arm64"
    run.assert_called_once()
    assert run.call_args.args[0] == ["/usr/sbin/sysctl", "-n", "hw.optional.arm64"]
    run.return_value.stdout = ""
    assert machine("darwin", "x86_64") == "x86_64"
    assert machine("darwin", "arm64") == "arm64"
    run.reset_mock()
    assert machine("linux", "x86_64") == "x86_64"
    run.assert_not_called()
native = "golang-" + ver.replace("-mavericks", "-native-mavericks") + ".pkg"
def fixture(work, name, url, digest):
    assert url.endswith("/" + ("SHA256SUMS" if name.endswith(".sums") else expected))
    path = work / name
    path.write_text(go[key] + "  " + expected + "\n")
    assert digest == (go["SUMS_SHA256"] if name.endswith(".sums") else go[key])
    return path
select.__globals__["fetch"] = fixture
for host, arch, expected, key in [("linux","x86_64",archive,"LINUX_SHA256"),
                                  ("darwin","arm64",arm64,"ARM64_SHA256"),
                                  ("darwin","x86_64",native,"SHA256")]:
    work = Path(host + arch)
    work.mkdir()
    cmd = select(go, work/"mirror", host, arch)
    assert cmd[0] == "sh"
    if arch == "arm64":
        assert Path(cmd[1]).name == "fetch_product_tar.sh"
        assert cmd[2:] == ["--platform", "macos-arm64", "go126-cross", ver]
    elif host == "linux":
        assert Path(cmd[1]).name == "fetch_product_tar.sh"
        assert cmd[2:] == ["--platform", "linux-x86_64", "go126-cross", ver]
    else:
        assert Path(cmd[1]).name == "fetch_product_pkg.sh" and cmd[2:] == ["--asset",native,"go126",ver]
for host, machine in [("linux","aarch64"), ("unknown","x86_64")]:
    try:
        select(go,Path("missing"),host,machine)
    except SystemExit as e:
        assert "unsupported" in str(e)
    else:
        raise AssertionError(machine)
go = module["pins"]("openssl35", VERSION=module["PORT"], SUMS_SHA256=module["SHA"],
                    LICENSE_SHA256=module["SHA"])
key = "SHA256"
expected = "openssl35-" + go["VERSION"] + "-macos-universal.tar.gz"
work = Path("ssl")
work.mkdir()
cmd = module["openssl_command"](go, work / "mirror")
assert Path(cmd[1]).name == "fetch_product_tar.sh"
assert cmd[2:] == ["--platform", "macos-universal", "--thin", "x86_64", "openssl35", go["VERSION"]]
go = module["pins"]("libcxx22", VERSION=module["PORT"], SUMS_SHA256=module["SHA"],
                    LICENSE_SHA256=module["SHA"])
expected = "libcxx22-" + go["VERSION"] + "-macos-universal.tar.gz"
work = Path("cxx")
work.mkdir()
cmd = module["libcxx_command"](go, work / "mirror")
assert Path(cmd[1]).name == "fetch_product_tar.sh"
assert cmd[2:] == ["--platform", "macos-universal", "--thin", "x86_64", "libcxx22", go["VERSION"]]
print("PASS Go host selection, OpenSSL and libcxx22 archive pins")
HOST
echo stale >cache/Paseo.zip
reject 'not the pinned'
test ! -e cache/Paseo.zip
for path in '../escaped' '/absolute' 'Paseo.app/../escaped' 'Paseo.app/link'; do
    python3 - "$path" <<'PY'
import hashlib, pathlib, sys, zipfile
archive = pathlib.Path("cache/Paseo.zip")
with zipfile.ZipFile(archive, "w") as z:
    z.writestr("Paseo.app/valid", "fixture")
    info = zipfile.ZipInfo(sys.argv[1])
    if info.filename.endswith("/link"):
        info.external_attr = 0o120777 << 16
    z.writestr(info, "../../escaped")
pathlib.Path("components/paseo/version").write_text(
    "SHA256=" + hashlib.sha256(archive.read_bytes()).hexdigest() + "\n")
PY
    reject 'unsafe ZIP'
done
python3 - <<'END'
import hashlib, pathlib, plistlib, zipfile
archive = pathlib.Path("cache/Paseo.zip")
with zipfile.ZipFile(archive, "w") as z:
    z.writestr("Paseo.app/Contents/Info.plist",
               plistlib.dumps({"CFBundleShortVersionString":"0.0.0"}))
pathlib.Path("components/paseo/version").write_text(
    "SHA256=" + hashlib.sha256(archive.read_bytes()).hexdigest() + "\n")
END
echo 1.0.0 >UPSTREAM_VERSION
reject 'bundled version'
echo 'PASS inputs'
