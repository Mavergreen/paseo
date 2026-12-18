#!/bin/sh
# platform: host-agnostic
set -eu
cd "$(dirname "$0")/.."
d=$(mktemp -d "${TMPDIR:-/tmp}/runtime.XXXXXX")
trap 'rm -rf "$d"' EXIT
mkdir -p "$d/usr/lib"
touch "$d/usr/lib/libSystem.B.dylib"
mkdir -p "$d/bin/lib" "$d/lib"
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
-L:*/node)
  echo "$2:"
  if [ -f "$2.bad" ]; then echo ' /usr/lib/libSystem.B.dylib (compatibility version 1)'; exit; fi
  printf '\t@rpath/lib%s.3.dylib (compatibility version 3.0.0)\n' crypto ssl ;;
-l:*/node) printf '  cmd LC_RPATH\n cmdsize 48\n path /usr/local/mavergreen/openssl35/lib (offset 12)\n' ;;
-L:*) echo "$2:"
  if [ -f "$2.malformed" ]; then echo " /usr/lib/missing"; exit; fi
  if [ -f "$2.bad" ]; then echo ' @rpath/libssl.3.dylib (compatibility version 3)'; exit; fi
  printf '\t/usr/lib/libSystem.B.dylib (compatibility version 1.0.0)\n' ;;
*) exit 1 ;;
esac
SH
chmod +x "$d/bin/llvm-otool"
for f in node esbuild electron-webkit-host lib/libssl.3.dylib lib/libcrypto.3.dylib; do
  echo x86_64 > "$d/$f"
  chmod +x "$d/$f"
done
check() {
  PASEO_SDK="$d" SHIPYARD_SCRIPTS="$d/bin" PATH="$d/bin:$PATH" sh build/runtimes.sh audit "$d" "$d/lib"
}
check
inputs="$d/inputs"
mkdir -p "$inputs/go126/bin" "$inputs/node24/bin" "$inputs/esbuild" "$inputs/openssl35"
cp "$d/node" "$inputs/node24/bin/node"
cp -R "$d/lib" "$inputs/openssl35/lib"
cat > "$inputs/go126/bin/go" <<'SH'
#!/bin/sh
[ "$GOOS:$GOARCH:$CGO_ENABLED" = darwin:amd64:0 ] || exit 1
while [ "$1" != -o ]; do shift; done
echo x86_64 > "$2"
chmod +x "$2"
SH
chmod +x "$inputs/go126/bin/go"
build() {
  PASEO_SDK="$d" SHIPYARD_SCRIPTS="$d/bin" PATH="$d/bin:$PATH" sh build/runtimes.sh build "$inputs" "$d"
}
build
mv "$inputs/openssl35/lib/libcrypto.3.dylib" "$d/crypto"
if build; then echo "accepted missing target OpenSSL"; exit 1; fi
for f in node esbuild; do
  echo incompatible > "$d/$f"
  if check; then echo "accepted incompatible $f"; exit 1; fi
  echo x86_64 > "$d/$f"
done
for f in electron-webkit-host lib/libssl.3.dylib; do
  mv "$d/$f" "$d/saved"
  if check; then echo "accepted missing $f"; exit 1; fi
  mv "$d/saved" "$d/$f"
done
for f in node esbuild electron-webkit-host; do
  touch "$d/$f.bad"
  if check; then echo "accepted bad load on $f"; exit 1; fi
  mv "$d/$f.bad" "$d/checked"
done
touch "$d/esbuild.malformed"
if check; then echo "accepted unparseable dependency"; exit 1; fi
mv "$d/esbuild.malformed" "$d/checked"
mv "$d/usr/lib/libSystem.B.dylib" "$d/absent"
if check; then echo "accepted missing system dependency"; exit 1; fi
echo 'PASS runtime fixtures'
