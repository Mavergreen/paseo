#!/bin/sh
# platform: host-agnostic
set -eu
test -f PUBLISH_HOLD
out=${1:?pass absolute output directory}
case "$out" in /*) test -d "$out";; *) exit 64;; esac
base=$(cat UPSTREAM_VERSION)
test -s "$out/paseo-$base-mavericks.1.pkg"
. tests/fixtures/next-paseo.version
python3 -I - "$base" "$VERSION" <<'PY'
import sys
def version(s):
    return tuple(map(int, s.split(".")))
if version(sys.argv[2]) <= version(sys.argv[1]):
    sys.exit('Refresh the newer upstream qualification input')
PY
work=$(mktemp -d "${RUNNER_TEMP:-/tmp}/paseo-upgrades.XXXXXXXX")
cleanup() {
  find "$work" -type d -exec chmod u+w {} +
  rm -rf "$work"
}
trap cleanup EXIT
SOURCE_DATE_EPOCH=$(sh "$SHIPYARD_SCRIPTS/source-date-epoch.sh")
export SOURCE_DATE_EPOCH
rebuild=$base-mavericks.2
shipyard-cmake --preset x86_64 -DPASEO_VERSION="$rebuild"
shipyard-cmake --build --preset x86_64 --target paseo-updater paseo_app
sh build/check.sh "$rebuild" package
cp "$MAVERICKS_BUILD_ROOT/$(basename "$PWD")-x86_64/dist/paseo-$rebuild.pkg" "$out/"

git archive HEAD >"$work/source.tar"
mkdir "$work/next-paseo"
tar -xf "$work/source.tar" -C "$work/next-paseo"
cd "$work/next-paseo"
printf '%s\n' "$VERSION" > UPSTREAM_VERSION
printf 'SHA256=%s\n' "$SHA256" > components/paseo/version
candidate=$VERSION-mavericks.1
export MAVERICKS_BUILD_ROOT="$work/build" PASEO_INPUT_CACHE="$work/cache"
sh build/check.sh "$candidate" build
build="$MAVERICKS_BUILD_ROOT/next-paseo-x86_64"
sh tests/pty-test.sh "$build/inputs"
sh build/check.sh "$candidate" package
cp "$build/dist/paseo-$candidate.pkg" "$out/"
