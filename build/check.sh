#!/bin/sh
# platform: host-agnostic
set -eu
cd "$(dirname "$0")/.."
. build/msc.sh
if [ "$(sh "$SHIPYARD/product-name.sh" identifier paseo)" != dev.mavergreen.paseo ] ||
   [ "$(sh "$SHIPYARD/product-name.sh" repo paseo)" != paseo ]; then
  echo "Install Shipyard with the Paseo registry entry before building." >&2
  exit 1
fi
MAVERICKS_BUILD_ROOT=${MAVERICKS_BUILD_ROOT:-${TMPDIR:-/tmp}/mm-build}
export MAVERICKS_BUILD_ROOT
SOURCE_DATE_EPOCH=$(sh "$SHIPYARD/source-date-epoch.sh")
export SOURCE_DATE_EPOCH
version=${1:-}
if [ -z "$version" ]; then
  version=$(sh "$SHIPYARD/release-version.sh" --product paseo)
fi
test -n "$version"
cl=$(sh "$SHIPYARD/fetch_clang22.sh" components/clang22)
export MAVERGREEN_CLANG22="$cl"
export MAVERGREEN_SDK10_9="$cl"
export INSTALL_NAME_TOOL="$cl/bin/llvm-install-name-tool"
export NM="$cl/bin/llvm-nm" LIPO="$cl/bin/llvm-lipo" OTOOL="$cl/bin/llvm-otool" STRINGS="$cl/bin/llvm-strings"
if [ "${2:-}" != package ]; then
  shipyard-cmake --preset x86_64 -DPASEO_VERSION="$version"
  shipyard-cmake --build --preset x86_64
  if [ "${2:-}" = build ]; then exit 0; fi
  sh "$SHIPYARD/run-repo-tests.sh" x86_64
fi
build="$MAVERICKS_BUILD_ROOT/$(basename "$PWD")-x86_64"
PASEO_APP="$build/Mavericks Paseo.app" sh packaging/macos/build_pkg.sh "$version" "$build/dist"
test -s "$build/dist/paseo-$version.pkg"
test -s "$build/dist/paseo-$version-macos-x86_64.tar.gz"
