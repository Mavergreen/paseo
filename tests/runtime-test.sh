#!/bin/sh
# platform: host-agnostic
set -eu
cd "$(dirname "$0")/.."
d=$(mktemp -d "${TMPDIR:-/tmp}/runtime.XXXXXX")
trap 'rm -rf "$d"' EXIT
mkdir -p "$d/usr/lib"
touch "$d/usr/lib/libSystem.B.dylib"
mkdir -p "$d/bin/lib" "$d/lib" "$d/cxx"
cat > "$d/bin/lib/mach-nm.sh" <<'SH'
shipyard_mach_tool() {
  [ "$1" = otool ] || return 1
  printf '%s\n' "$SHIPYARD_SCRIPTS/llvm-otool"
}
SH
printf '#!/bin/sh\nexit 99\n' > "$d/bin/otool"
chmod +x "$d/bin/otool"
cat > "$d/bin/assert_binary_compatible.sh" <<'SH'
set -e
for f do grep -qx x86_64 "$f" || exit 1; done
SH
cat > "$d/bin/llvm-otool" <<'SH'
#!/bin/sh
if [ "$1" = -arch ]; then [ "$2" = x86_64 ] || exit 1; shift 2; fi
case "$1:$2" in
-L:*/node|-L:*/libnode.*.dylib)
  echo "$2:"
  if [ -f "$2.bad" ]; then echo ' /usr/lib/libSystem.B.dylib (compatibility version 1)'; exit; fi
  printf '\t@rpath/%s.dylib (compatibility version 3.0.0)\n' libnode.137 libcrypto.3 libssl.3 libc++.1 ;;
-l:*/node|-l:*/libnode.*.dylib)
  printf '  cmd LC_LOAD_DYLINKER\n name /usr/lib/dyld (offset 12)\n'
  for name in openssl35 libcxx22; do
    printf '  cmd LC_RPATH\n cmdsize 48\n path /usr/local/mavergreen/%s/lib (offset 12)\n' "$name"
  done
  if [ -f "$2.astray" ]; then printf '  cmd LC_RPATH\n cmdsize 48\n path /elsewhere (offset 12)\n'; fi
  case "$2" in */node) printf '  cmd LC_RPATH\n cmdsize 48\n path @loader_path/ (offset 12)\n' ;; esac ;;
-L:*/libc++.1.dylib)
  echo "$2:"
  if [ -f "$2.bad" ]; then echo ' /usr/lib/libSystem.B.dylib (compatibility version 1)'; exit; fi
  printf '\t%s (compatibility version 1.0.0)\n' @rpath/libc++.1.dylib @loader_path/libc++abi.1.dylib ;;
-L:*/libc++abi.1.dylib)
  printf '%s:\n\t%s (compatibility version 1.0.0)\n' "$2" /usr/local/mavergreen/libcxx22/lib/libc++abi.1.dylib ;;
-L:*) echo "$2:"
  if [ -f "$2.malformed" ]; then echo " /usr/lib/missing"; exit; fi
  if [ -f "$2.bad" ]; then echo ' @rpath/libssl.3.dylib (compatibility version 3)'; exit; fi
  printf '\t/usr/lib/libSystem.B.dylib (compatibility version 1.0.0)\n' ;;
*) exit 1 ;;
esac
SH
chmod +x "$d/bin/llvm-otool"
for f in node libnode.137.dylib esbuild electron-webkit-host lib/libssl.3.dylib lib/libcrypto.3.dylib \
  cxx/libc++.1.dylib cxx/libc++abi.1.dylib; do
  echo x86_64 > "$d/$f"
  chmod +x "$d/$f"
done
check() {
  PASEO_SDK="$d" SHIPYARD_SCRIPTS="$d/bin" PATH="$d/bin:$PATH" sh build/runtimes.sh audit "$d" "$d/lib" "$d/cxx"
}
check
inputs="$d/inputs"
mkdir -p "$inputs/go126/bin" "$inputs/node24/bin" "$inputs/node24/lib" "$inputs/esbuild" "$inputs/openssl35" "$inputs/libcxx22"
cp "$d/node" "$inputs/node24/bin/node"
cp "$d/libnode.137.dylib" "$inputs/node24/lib/"
cp -R "$d/lib" "$inputs/openssl35/lib"
cp -R "$d/cxx" "$inputs/libcxx22/lib"
manifest() {
  python3 -I - "$inputs/node24/mavergreen.plist" "$@" <<'PY'
import plistlib, sys
with open(sys.argv[1], "wb") as out:
    plistlib.dump({"requires": sys.argv[2:]}, out)
PY
}
declared=$(cat packaging/paseo.requires)
manifest $declared ca-certs
cat > "$d/bin/edit" <<'SH'
#!/bin/sh
[ "$1 $2 $3" = '-rpath /usr/local/mavergreen/node24/lib @loader_path/' ] && [ "${4##*/}" = node ] && [ "$#" -eq 4 ]
SH
chmod +x "$d/bin/edit"
cat > "$d/bin/fetch_clang22.sh" <<SH
#!/bin/sh
printf '%s\n' '$d/clang22'
SH
chmod +x "$d/bin/fetch_clang22.sh"
cat > "$inputs/go126/bin/go" <<SH
#!/bin/sh
[ "\$GOOS:\$GOARCH:\$CGO_ENABLED" = darwin:amd64:0 ] || exit 1
[ "\$MAVERGREEN_CLANG22" = '$d/clang22' ] || { echo "unexpected MAVERGREEN_CLANG22=\$MAVERGREEN_CLANG22" >&2; exit 1; }
[ "\$MAVERGREEN_SDK10_9" = '$d/clang22' ] || { echo "unexpected MAVERGREEN_SDK10_9=\$MAVERGREEN_SDK10_9" >&2; exit 1; }
while [ "\$1" != -o ]; do shift; done
echo x86_64 > "\$2"
chmod +x "\$2"
SH
chmod +x "$inputs/go126/bin/go"
build() {
  INSTALL_NAME_TOOL="$d/bin/edit" PASEO_SDK="$d" SHIPYARD_SCRIPTS="$d/bin" PATH="$d/bin:$PATH" sh build/runtimes.sh build "$inputs" "$d"
}
touch "$d/libnode.136.dylib"
build
test ! -e "$d/libnode.136.dylib"
refuse_floor() {
  if build >"$d/log" 2>&1; then echo "accepted $1"; exit 1; fi
  grep -F "$1" "$d/log"
}
manifest $(printf '%s\n' $declared | sed '/^openssl35/s/$/9/') ca-certs
refuse_floor 'but the pinned node24 requires'
manifest $declared ca-certs icu
refuse_floor 'but the pinned node24 requires'
manifest $declared ca-certs
build
mv "$inputs/openssl35/lib/libcrypto.3.dylib" "$d/crypto"
if build; then echo "accepted missing target OpenSSL"; exit 1; fi
for f in node esbuild; do
  echo incompatible > "$d/$f"
  if check; then echo "accepted incompatible $f"; exit 1; fi
  echo x86_64 > "$d/$f"
done
for f in electron-webkit-host libnode.137.dylib lib/libssl.3.dylib cxx/libc++.1.dylib; do
  mv "$d/$f" "$d/saved"
  if check; then echo "accepted missing $f"; exit 1; fi
  mv "$d/saved" "$d/$f"
done
for f in node libnode.137.dylib cxx/libc++.1.dylib esbuild electron-webkit-host; do
  touch "$d/$f.bad"
  if check; then echo "accepted bad load on $f"; exit 1; fi
  mv "$d/$f.bad" "$d/checked"
done
for f in node libnode.137.dylib; do
  touch "$d/$f.astray"
  if check; then echo "accepted a stray search path on $f"; exit 1; fi
  mv "$d/$f.astray" "$d/checked"
done
touch "$d/esbuild.malformed"
if check; then echo "accepted unparseable dependency"; exit 1; fi
mv "$d/esbuild.malformed" "$d/checked"
mv "$d/usr/lib/libSystem.B.dylib" "$d/absent"
if check; then echo "accepted missing system dependency"; exit 1; fi
python3 -I - <<'PY'
from runpy import run_path
check = run_path("build/check-floors.py")["check"]
node = ["openssl35>=3.5.10-mavericks.25"]
check(node, node, {"openssl35": "3.5.10-mavericks.25"})
check(node, node, {"openssl35": "3.6.0-mavericks.1"})
try:
    check(node, node, {"openssl35": "3.5.10-mavericks.9"})
except SystemExit as error:
    assert "below" in str(error)
else:
    raise AssertionError("accepted a pin below its floor")
PY
echo 'PASS runtime fixtures and requirement floors'
