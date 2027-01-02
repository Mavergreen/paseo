#!/bin/sh
# platform: host-agnostic
set -eu
scripts=${SHIPYARD_SCRIPTS:?}
. "$scripts/lib/mach-nm.sh"
OTOOL=$(shipyard_mach_tool otool)
export OTOOL
mg=/usr/local/mavergreen
fail() { echo "$*" >&2; exit 1; }
find_libnode() {
  set -- "$1"/libnode.*.dylib
  [ "$#" -eq 1 ] && [ -f "$1" ] || fail "expected one libnode in ${1%/*}"
  printf '%s\n' "${1##*/}"
}
rpaths() {
  "$OTOOL" -l "$1" | awk '$1=="cmd" {r=($2=="LC_RPATH")} r && $1=="path" {sub(/^[[:space:]]*path /,""); sub(/ \(offset [0-9]+\)$/,""); print}' | sort
}
audit() {
  dir=$1
  ssl=$2
  cxx=$3
  libnode=$(find_libnode "$dir")
  for file in "$dir/node" "$dir/$libnode" "$dir/esbuild" "$dir/electron-webkit-host" \
    "$ssl/libssl.3.dylib" "$ssl/libcrypto.3.dylib" "$cxx/libc++.1.dylib" "$cxx/libc++abi.1.dylib"; do
    [ -f "$file" ] && [ -x "$file" ] && [ ! -L "$file" ] || fail "missing runtime: $file"
    MAVERICKS_ALLOW_ARCHS=x86_64 sh "$scripts/assert_binary_compatible.sh" "$file"
    openssl='@rpath/libcrypto.3.dylib @rpath/libssl.3.dylib'
    case "${file##*/}" in
      node|"$libnode") needs="@rpath/$libnode $openssl @rpath/libc++.1.dylib" may= ;;
      libssl.3.dylib|libcrypto.3.dylib) needs= may=$openssl ;;
      libc++.1.dylib) needs='@loader_path/libc++abi.1.dylib' may=@rpath/libc++.1.dylib ;;
      libc++abi.1.dylib) needs= may=$mg/libcxx22/lib/libc++abi.1.dylib ;;
      *) needs= may= ;;
    esac
    loads=$("$OTOOL" -arch x86_64 -L "$file")
    printf '%s\n' "$loads" | awk -v needs="$needs" -v may="$may" '
      BEGIN {n=split(needs, need, " "); m=split(may, extra, " ")
             for (i=1;i<=n;i++) ok[need[i]]=1; for (i=1;i<=m;i++) ok[extra[i]]=1}
      NR == 1 { next }
      !/ \(compatibility version [^)]+\)$/ {exit 1}
      /(^|\/)\.\./ {exit 1}
      /^[[:space:]]+(\/usr\/lib\/|\/System\/Library\/Frameworks\/)/ {next}
      $1 in ok {seen[$1]=1; next}
      {exit 1}
      END {if (NR < 2) exit 1; for (i=1;i<=n;i++) if (!seen[need[i]]) exit 1}
    ' || fail "unresolved dependency: $file"
    printf '%s\n' "$loads" | sed -n '2,$s/^[[:space:]]*\(\/.*\) (compatibility version .*/\1/p' |
      while IFS= read -r dep; do
        case " $may " in *" $dep "*) continue ;; esac
        [ -f "${PASEO_SDK:?}$dep" ] || fail "missing in target SDK: $dep"
      done || fail "target dependency unavailable: $file"
  done
  shared=$(printf '%s\n' "$mg/libcxx22/lib" "$mg/openssl35/lib")
  [ "$(rpaths "$dir/$libnode")" = "$shared" ] || fail "unexpected library search paths: $libnode"
  [ "$(rpaths "$dir/node")" = "$(printf '%s\n' @loader_path/ "$shared" | sort)" ] ||
    fail "unexpected library search paths: node (10.9's dyld ignores @loader_path without a slash after it)"
}
case ${1:-} in
  audit) audit "${2:?}" "${3:?}" "${4:?}" ;;
  build)
    inputs=$(cd "${2:?}" && pwd -P)
    out=${3:?}
    python3 -I "$(dirname "$0")/check-floors.py" "$inputs"
    mkdir -p "$out"
    rm -f "$out"/libnode.*.dylib
    cp "$inputs/node24/bin/node" "$out/node"
    libnode=$(find_libnode "$inputs/node24/lib")
    cp "$inputs/node24/lib/$libnode" "$out/$libnode"
    "${INSTALL_NAME_TOOL:?}" -rpath "$mg/node24/lib" @loader_path/ "$out/node"
    out=$(cd "$out" && pwd -P)
    if [ -z "${MAVERGREEN_CLANG22:-}" ]; then
      MAVERGREEN_CLANG22=$(sh "$scripts/fetch_clang22.sh" "$(dirname "$0")/../components/clang22")
    fi
    if [ -z "${MAVERGREEN_SDK10_9:-}" ]; then
      MAVERGREEN_SDK10_9="$MAVERGREEN_CLANG22"
    fi
    export MAVERGREEN_CLANG22 MAVERGREEN_SDK10_9
    export GOFLAGS= GOAMD64=v1
    export GOROOT="$inputs/go126" GOTOOLCHAIN=local GOENV=off GOWORK=off
    export GOPATH="$out/gopath" GOCACHE="$out/gocache" GOPROXY="file://$inputs/goproxy"
    export GOSUMDB=off GOPRIVATE='' GONOPROXY=none
    (cd "$inputs/esbuild" && GOOS=darwin GOARCH=amd64 CGO_ENABLED=0 "$GOROOT/bin/go" build -mod=readonly -trimpath -o "$out/esbuild" ./cmd/esbuild) || exit $?
    audit "$out" "$inputs/openssl35/lib" "$inputs/libcxx22/lib"
    ;;
  *) fail 'usage: runtimes.sh build INPUTS OUT | audit RUNTIMES OPENSSL_LIB LIBCXX_LIB' ;;
esac
