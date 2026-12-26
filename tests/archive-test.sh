#!/bin/sh
# platform: host-agnostic
set -eu
cd "$(dirname "$0")/.."
. build/msc.sh
work=$(mktemp -d "${TMPDIR:-/tmp}/paseo-archive.XXXXXX")
trap 'rm -rf "$work"' EXIT
export PASEO_APP="$work/Mavericks Paseo.app" SHIPYARD_SCRIPTS="$work/scripts"
res="$PASEO_APP/Contents/Resources"
mkdir -p "$res/bin" "$work/scripts" "$work/inputs/openssl35/lib" "$work/inputs/libcxx22/lib"
cp packaging/paseo "$res/bin/paseo"
for file in node libnode.137.dylib; do
  printf 'original\n' > "$res/$file"
  chmod +x "$res/$file"
done
for lib in ssl crypto; do
  cp "$res/node" "$work/inputs/openssl35/lib/lib$lib.3.dylib"
done
for lib in c++ c++abi; do
  cp "$res/node" "$work/inputs/libcxx22/lib/lib$lib.1.dylib"
done
mkdir -p "$work/repo/packaging/macos"
cp packaging/macos/archive.sh "$work/repo/packaging/macos/"
cp packaging/paseo.standalone-bundled packaging/paseo.requires "$work/repo/packaging/"
echo 'exit 0' > "$work/repo/packaging/macos/notices.sh"
echo 'exit 0' > "$work/scripts/assert_binary_compatible.sh"
for script in stage_standalone stage_pkg_from_archive; do
  printf 'exec sh "%s/%s.sh" "$@"\n' "$SHIPYARD" "$script" > "$work/scripts/$script.sh"
done
cat > "$work/edit" <<'EDIT'
#!/bin/sh
set -eu
test "$#" -eq 7
test "$1 $2 $3" = '-rpath /usr/local/mavergreen/openssl35/lib @loader_path/openssl35/lib'
test "$4 $5 $6" = '-rpath /usr/local/mavergreen/libcxx22/lib @loader_path/libcxx22/lib'
echo edited > "$7"
EDIT
chmod +x "$work/edit"
export INSTALL_NAME_TOOL="$work/edit" SOURCE_DATE_EPOCH=1700000000
file="$work/paseo-1-macos-x86_64.tar.gz"
sh "$work/repo/packaging/macos/archive.sh" 1 "$file" "$work/stage"
tar -xzf "$file" -C "$work"
a="$work/paseo-1/Mavericks Paseo.app/Contents/Resources"
b="$work/stage/Applications/Mavericks Paseo.app/Contents/Resources"
test -f "$a/openssl35/lib/libcrypto.3.dylib"
test -f "$a/openssl35/lib/libssl.3.dylib"
test -f "$a/libcxx22/lib/libc++.1.dylib"
test -f "$a/libcxx22/lib/libc++abi.1.dylib"
test ! -L "$a/openssl35"
test ! -L "$a/libcxx22"
test ! -e "$a/.paseo-managed"
grep -qx 1 "$b/.paseo-managed"
test "$(readlink "$b/openssl35")" = /usr/local/mavergreen/openssl35
test "$(readlink "$b/libcxx22")" = /usr/local/mavergreen/libcxx22
test "$(readlink "$work/paseo-1/bin/paseo")" = "../Mavericks Paseo.app/Contents/Resources/bin/paseo"
test "$(readlink "$work/stage/usr/local/mavergreen/paseo/bin/paseo")" = "/Applications/Mavericks Paseo.app/Contents/Resources/bin/paseo"
for file in node libnode.137.dylib; do
  grep -qx original "$res/$file"
  grep -qx edited "$a/$file"
  cmp "$a/$file" "$b/$file"
done
mkdir "$work/outside"
ln -s "$work/outside" "$res/openssl35"
if sh "$work/repo/packaging/macos/archive.sh" 1 "$file" "$work/refused"; then exit 1; fi
test ! -e "$work/outside/lib"
unlink "$res/openssl35"
for name in node libnode.137.dylib; do
  mv "$res/$name" "$work/original"
  ln -s "$work/original" "$res/$name"
  if sh "$work/repo/packaging/macos/archive.sh" 1 "$file" "$work/refused"; then exit 1; fi
  grep -qx original "$work/original"
  unlink "$res/$name"
  mv "$work/original" "$res/$name"
done
echo 'PASS archive relocation, package derivation and original app isolation'
