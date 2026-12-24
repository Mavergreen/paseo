#!/bin/sh
# platform: macOS-only -- verify the installed package in the Mavericks guest
set -eu
[ -n "${PASEO_EXPECT_VERSION:-}" ] || exit 77
[ "$(sw_vers -productVersion)" = 10.9.5 ]
manifest=/usr/local/mavergreen/paseo/mavergreen.plist
[ "$(/usr/libexec/PlistBuddy -c 'Print :version' "$manifest")" = "$PASEO_EXPECT_VERSION" ]
home=$(mktemp -d "${TMPDIR:-/tmp}/paseo-smoke.XXXXXXXX")
trap 'rm -rf "$home"' EXIT
res='/Applications/Mavericks Paseo.app/Contents/Resources'
export HOME="$home"
version=$(sh tests/lib/offline.sh /usr/local/mavergreen/bin/paseo --version)
printf '%s\n' "$version" | grep -F "$(cat UPSTREAM_VERSION)"
"$res/node" --version
"$res/node" -e 'require(process.argv[1])' "$res/app/node_modules/node-pty/prebuilds/darwin-x64/pty.node"
"$res/app/node_modules/@esbuild/darwin-x64/bin/esbuild" --version
"$res/node" -e 'require(process.argv[1]).transform("let a=1").then(r=>{if(!r.code.includes("let a = 1"))process.exit(1);console.log("PASS esbuild API, as plugins compile")},e=>{console.error(e.message);process.exit(1)})' "$res/app/node_modules/esbuild"
sh tests/trust-test.sh "$res/node"
