#!/bin/sh
# platform: host-agnostic
set -eu
scripts=${SHIPYARD_SCRIPTS:?}
. "$scripts/lib/mach-nm.sh"
OTOOL=$(shipyard_mach_tool otool)
export OTOOL
fail() { echo "$*" >&2; exit 1; }
audit() {
  dir=$1
  libs=$2
  for file in "$dir/node" "$dir/esbuild" "$dir/electron-webkit-host" "$libs/libssl.3.dylib" "$libs/libcrypto.3.dylib"; do
    [ -f "$file" ] && [ -x "$file" ] && [ ! -L "$file" ] || fail "missing runtime: $file"
    MAVERICKS_ALLOW_ARCHS=x86_64 sh "$scripts/assert_binary_compatible.sh" "$file"
    loads=$("$OTOOL" -arch x86_64 -L "$file")
    printf '%s\n' "$loads" | awk -v name="${file##*/}" '
      NR == 1 { next }
      !/ \(compatibility version [^)]+\)$/ {exit 1}
      /(^|\/)\.\./ {exit 1}
      /^[[:space:]]+(\/usr\/lib\/|\/System\/Library\/Frameworks\/)/ {next}
      /^[[:space:]]+@rpath\/lib(ssl|crypto)\.3\.dylib \(/ {
        if (name=="node" || name=="libssl.3.dylib" || name=="libcrypto.3.dylib") {
          seen[$1]++; next
        }
      }
      {exit 1}
      END {if (NR < 2 || (name=="node" &&
        (!seen["@rpath/libcrypto.3.dylib"] || !seen["@rpath/libssl.3.dylib"]))) exit 1}
    ' || fail "unresolved dependency: $file"
    printf '%s\n' "$loads" | sed -n '2,$s/^[[:space:]]*\(\/.*\) (compatibility version .*/\1/p' |
      while IFS= read -r dep; do
        [ -f "${PASEO_SDK:?}$dep" ] || fail "missing in target SDK: $dep"
      done || fail "target dependency unavailable: $file"
  done
  commands=$("$OTOOL" -l "$dir/node")
  printf '%s\n' "$commands" | awk '
    $1=="cmd" && $2=="LC_RPATH" {r++; getline; getline; if ($0 ~ /^[[:space:]]*path \/usr\/local\/mavergreen\/openssl35\/lib \(offset [0-9]+\)$/) ok++}
    END {exit !(r==1 && ok==1)}
  ' || fail 'unexpected Node OpenSSL search path'
}
case ${1:-} in
  audit) audit "${2:?}" "${3:?}" ;;
  build)
    inputs=$(cd "${2:?}" && pwd -P)
    out=${3:?}
    mkdir -p "$out"
    cp "$inputs/node24/bin/node" "$out/node"
    out=$(cd "$out" && pwd -P)
    export GOFLAGS= GOAMD64=v1
    export GOROOT="$inputs/go126" GOTOOLCHAIN=local GOENV=off GOWORK=off
    export GOPATH="$out/gopath" GOCACHE="$out/gocache" GOPROXY="file://$inputs/goproxy"
    export GOSUMDB=off GOPRIVATE='' GONOPROXY=none
    (cd "$inputs/esbuild" && GOOS=darwin GOARCH=amd64 CGO_ENABLED=0 "$GOROOT/bin/go" build -mod=readonly -trimpath -o "$out/esbuild" ./cmd/esbuild) || exit $?
    audit "$out" "$inputs/openssl35/lib"
    ;;
  *) fail 'usage: runtimes.sh build INPUTS OUT | audit RUNTIMES OPENSSL_LIB' ;;
esac
