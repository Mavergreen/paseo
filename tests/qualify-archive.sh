#!/bin/sh
# platform: macOS-only -- run against a standalone archive on Mavericks
set -eu
[ "$#" -eq 2 ] || exit 77
test "$(sw_vers -productVersion)" = 10.9.5
work=$(mktemp -d /private/tmp/paseo-archive.XXXXXXXX)
trap 'rm -rf "$work"' EXIT
mkdir "$work/home" "$work/path with spaces"
export HOME="$work/home"
tar -xzf "$1" -C "$work/path with spaces"
root="$work/path with spaces/paseo-$2"
app="$root/Mavericks Paseo.app"
res="$app/Contents/Resources"
for name in openssl35 libcxx22; do
  test -d "$res/$name/lib" && test ! -L "$res/$name"
done
for name in node24 openssl35 libcxx22; do
  test ! -e "/usr/local/mavergreen/$name" || { echo "$name is installed, so this cannot show the archive stands alone"; exit 1; }
done
test ! -e "$res/.paseo-managed"
test -L "$root/bin/paseo"
test "$(sh tests/lib/offline.sh "$root/bin/paseo" --version)" = "$(cat UPSTREAM_VERSION)"
echo "PASS standalone CLI $(cat UPSTREAM_VERSION)"
export PATH="$res:/usr/bin:/bin:/usr/sbin:/sbin"
node --version
"$res/app/node_modules/@esbuild/darwin-x64/bin/esbuild" --version
"$res/node" -e 'require(process.argv[1]).transform("let a=1").then(r=>{if(!r.code.includes("let a = 1"))process.exit(1);console.log("PASS esbuild API, as plugins compile")},e=>{console.error(e.message);process.exit(1)})' "$res/app/node_modules/esbuild"
sh tests/lib/offline.sh node - "$res" <<'JS'
const assert = require('node:assert/strict')
const pty = require(process.argv[2]+'/app/node_modules/node-pty')
const child = pty.spawn('/bin/echo',['pty-round-trip'],{env:{PATH:'/usr/bin:/bin'},cwd:process.env.HOME})
const deadline = setTimeout(()=>{child.kill(); process.exit(1)},15000)
let result = ''
child.onData(data => { result += data })
child.onExit(({exitCode})=>{
  clearTimeout(deadline)
  assert.equal(exitCode,0)
  assert.equal(result,'pty-round-trip\r\n')
  console.log('PASS PTY round trip')
})
JS
sh tests/trust-test.sh "$res/node"
sh tests/listeners-test.sh "$app"
sh tests/profile-test.sh "$app"
sh tests/codex-release.sh "$app"
sh tests/attachment-bytes.sh "$app"
sh tests/lib/offline.sh sh tests/test-lifecycle.sh
sh tests/test-desktop.sh setup "$app"
sh tests/lib/offline.sh node tests/desktop/update-renderer.cjs "$app"
