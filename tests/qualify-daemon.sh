#!/bin/sh
# platform: macOS-only -- only in the disposable CI guest after package smoke tests
set -eu
[ "${1:-}" = --disposable-provisioned-guest ] || exit 77
test -f /private/tmp/paseo-stock-passed
test -f PUBLISH_HOLD
test "$(sw_vers -productVersion)" = 10.9.5
res='/Applications/Mavericks Paseo.app/Contents/Resources'
node="$res/node"
umask 077
home=$(mktemp -d /private/tmp/qXXXXXXXX)
socket=$home/probe.sock
mkdir "$home/data"
cat >"$home/data/config.json" <<JSON
{"version":1,"daemon":{"listen":"$socket","relay":{"enabled":false},"mcp":{"enabled":false}},
 "features":{"dictation":{"enabled":false},"voiceMode":{"enabled":false},"webUi":{"enabled":false}}}
JSON
isolated() {
  env -i HOME="$home" PASEO_HOME="$home/data" TMPDIR="$home" SHELL=/bin/sh PATH=/usr/bin:/bin \
    sandbox-exec -D HOME="$home" -D NODE="$node" -f tests/fixtures/daemon.sb "$@"
}
cli() { isolated /bin/sh "$res/bin/paseo" "$@"; }
isolated "$node" tests/fixtures/socket-probe.cjs
test ! -S "$socket"
test "$(cli --version)" = "$(cat UPSTREAM_VERSION)"
stop_private() { cli daemon stop --home "$home/data"; }
trap stop_private EXIT
cli daemon start --home "$home/data" --timeout 90
test -S "$socket"
id=$(stat -f %i "$socket")
for pass in 1 2; do
  cli --host "unix://$socket" ls -a --json >"$home/result.json"
  isolated "$node" -e 'require("node:assert/strict").deepEqual(require(process.argv[1]),[])' "$home/result.json"
  test "$(stat -f %i "$socket")" = "$id"
  echo "PASS client $pass exited with socket inode $id still present"
done
set -- "$home/paseo-$(id -u)"/tw-*.sock
if [ "$#" -ne 1 ] || [ ! -S "$1" ]; then
  echo 'Missing or ambiguous terminal worker socket'
  grep -F 'TerminalWorkerLaunchError' "$home/data/daemon.log" | cut -c1-600
  exit 1
fi
echo 'PASS terminal worker socket present'
stop_private
trap - EXIT
test ! -S "$socket"
rm -rf "$home"
echo 'PASS guest daemon stopped and removed the private socket'
