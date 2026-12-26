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
libnode=$(cd "$res" && ls libnode.*.dylib)
test -f "$res/$libnode" && test ! -L "$res/$libnode" || exit 1
set -- openssl35/lib/libssl.3.dylib openssl35/lib/libcrypto.3.dylib \
  libcxx22/lib/libc++.1.dylib libcxx22/lib/libc++abi.1.dylib
mkdir "$res/openssl35" "$res/libcxx22"
mkdir "$res/openssl35/lib" "$res/libcxx22/lib"
for lib do
  src="$inputs/$lib"
  test -f "$src" && test ! -L "$src" || exit 1
  install -m 755 "$src" "$res/$lib"
done
for file in node "$libnode"; do
  "${INSTALL_NAME_TOOL:?}" -rpath /usr/local/mavergreen/openssl35/lib @loader_path/openssl35/lib \
    -rpath /usr/local/mavergreen/libcxx22/lib @loader_path/libcxx22/lib "$res/$file"
done
for file in node "$libnode" "$@"; do
  MAVERICKS_ALLOW_ARCHS=x86_64 sh "$scripts/assert_binary_compatible.sh" "$res/$file"
done
ln -s "/Applications/$path/bin/paseo" "$bin/paseo"
sh "$scripts/stage_standalone.sh" "$root" paseo "$version" x86_64 "$archive"
printf '%s\n' "$version" > "$work/pkg-version"
requires=$(sed 's/^/--requires /' "$repo/packaging/paseo.requires")
ln -s /usr/local/mavergreen/openssl35 "$work/openssl35"
ln -s /usr/local/mavergreen/libcxx22 "$work/libcxx22"
sh "$scripts/stage_pkg_from_archive.sh" --repo "$repo" $requires \
  --pkg-only "$work/pkg-version=$path/.paseo-managed" \
  --pkg-only "$work/openssl35=$path/openssl35" --pkg-only "$work/libcxx22=$path/libcxx22" "$archive" "$repo/packaging/paseo.standalone-bundled" "$stage"
for name in openssl35 libcxx22; do
  test "$(readlink "$stage/Applications/$path/$name")" = "/usr/local/mavergreen/$name"
done
test "$(readlink "$stage/usr/local/mavergreen/paseo/bin/paseo")" = "/Applications/$path/bin/paseo"
cmp "$res/node" "$stage/Applications/$path/node"
cmp "$res/$libnode" "$stage/Applications/$path/$libnode"
