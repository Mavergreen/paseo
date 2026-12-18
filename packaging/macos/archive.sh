#!/bin/sh
# platform: host-agnostic
set -eu
version=${1:?usage: archive.sh VERSION ARCHIVE STAGE}
archive=${2:?}
stage=${3:?}
here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../.." && pwd)
scripts=${SHIPYARD_SCRIPTS:?}
app=${PASEO_APP:?}
inputs=$(dirname "$app")/inputs
work=$(mktemp -d "${TMPDIR:-/tmp}/paseo-archive.XXXXXX")
trap 'rm -rf "$work"' EXIT
root=$work/root
bin=$root/usr/local/mavergreen/paseo/bin
path='Mavericks Paseo.app/Contents/Resources'
res="$root/Applications/$path"
mkdir -p "$bin" "$root/Applications"
cp -pRP "$app" "$root/Applications/Mavericks Paseo.app"
for dir in "$root/Applications/Mavericks Paseo.app/Contents" "$res" "$res/bin"; do
  test -d "$dir" && test ! -L "$dir" || exit 1
done
test ! -e "$res/.launch-ready" && test ! -L "$res/.launch-ready" || exit 1
test ! -e "$res/.paseo-managed" && test ! -L "$res/.paseo-managed" || exit 1
test -f "$res/node" && test -x "$res/node" && test ! -L "$res/node" || exit 1
if [ -f "$res/.paseo-build" ]; then unlink "$res/.paseo-build"; fi
sh "$here/notices.sh" "$inputs" "$res"
mkdir "$res/openssl35"
mkdir "$res/openssl35/lib"
for lib in libssl.3.dylib libcrypto.3.dylib; do
  src="$inputs/openssl35/lib/$lib"
  test -f "$src" && test ! -L "$src" || exit 1
  install -m 755 "$src" "$res/openssl35/lib/$lib"
done
"${INSTALL_NAME_TOOL:?}" -rpath /usr/local/mavergreen/openssl35/lib @loader_path/openssl35/lib "$res/node"
MAVERICKS_ALLOW_ARCHS=x86_64 sh "$scripts/assert_binary_compatible.sh" "$res/node" \
  "$res/openssl35/lib/libcrypto.3.dylib" "$res/openssl35/lib/libssl.3.dylib"
ln -s "/Applications/$path/bin/paseo" "$bin/paseo"
sh "$scripts/stage_standalone.sh" "$root" paseo "$version" x86_64 "$archive"
printf '%s\n' "$version" > "$work/pkg-version"
ln -s /usr/local/mavergreen/openssl35 "$work/managed"
sh "$scripts/stage_pkg_from_archive.sh" --repo "$repo" --requires openssl35 \
  --pkg-only "$work/pkg-version=$path/.paseo-managed" \
  --pkg-only "$work/managed=$path/openssl35" "$archive" "$repo/packaging/paseo.standalone-bundled" "$stage"
test "$(readlink "$stage/Applications/$path/openssl35")" = /usr/local/mavergreen/openssl35
test "$(readlink "$stage/usr/local/mavergreen/paseo/bin/paseo")" = "/Applications/$path/bin/paseo"
cmp "$res/node" "$stage/Applications/$path/node"
