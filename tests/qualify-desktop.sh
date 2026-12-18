#!/bin/sh
# platform: macOS-only -- disposable guest Aqua session only
set -eu
[ "${1:-}" = --disposable-aqua-guest ] || exit 77
test -f PUBLISH_HOLD
test -f /private/tmp/paseo-stock-passed
test "$(sw_vers -productVersion)" = 10.9.5
test "$(id -un)" = vagrant
test "$(launchctl managername)" = Aqua
sudo /sbin/pfctl -si | grep 'Status: Enabled'
sudo /sbin/pfctl -sr | sudo cmp - /var/root/paseo-pf.rules
app='/Applications/Mavericks Paseo.app/Contents'
res="$app/Resources"
exe="$app/MacOS/Paseo"
node="$res/node"
umask 077
home=$(mktemp -d /private/tmp/qXXXXXXXX)
socket=$home/probe.sock
mkdir "$home/data"
cat >"$home/data/config.json" <<JSON
{"version":1,"daemon":{"listen":"$socket","relay":{"enabled":false},"mcp":{"enabled":false}},
 "features":{"dictation":{"enabled":false},"voiceMode":{"enabled":false},"webUi":{"enabled":false}}}
JSON
for tool in claude codex pi gemini agy opencode; do
  if command -v "$tool" >/dev/null 2>&1; then echo "Unexpected provider $tool"; exit 1; fi
done
sed '/^[(]allow process-exec/d' tests/fixtures/daemon.sb >"$home/profile"
echo '(allow process-exec (literal (param "DESKTOP")) (literal (param "NODE")) (literal "/usr/sbin/scutil"))' >>"$home/profile"
isolated() {
  exec env -i HOME="$home" PASEO_HOME="$home/data" TMPDIR="$home" SHELL=/bin/sh PATH=/usr/bin:/bin:/usr/sbin:/sbin \
    /usr/bin/sandbox-exec -D HOME="$home" -D NODE="$node" -D DESKTOP="$exe" -f "$home/profile" "$@"
}
( isolated "$node" tests/fixtures/socket-probe.cjs ) || exit 1
test ! -S "$socket"
test ! -e "$home/data/paseo.pid"
isolated "$exe" >"$home/desktop.log" 2>&1 &
pid=$!
window() { /usr/bin/python -E -s tests/fixtures/window.py "$pid" "$@"; }
diagnose() {
  echo "Desktop pid $pid"
  grep -Ei 'error|failed|exception|denied|not permitted|crash|cannot|unsupported' "$home/desktop.log" | tail -15 | cut -c1-200 || :
  test ! -f "$home/window" || cat "$home/window"
  test ! -f "$home/data/paseo.pid" || echo 'Paseo lock present'
  test ! -S "$socket" || echo 'Paseo socket present'
  if kill -0 "$pid" 2>/dev/null; then window quit || :; fi
}
trap diagnose EXIT
limit=$(( $(date +%s) + 120 ))
while :; do
  kill -0 "$pid"
  if window >"$home/window" 2>&1 && test -S "$socket" && test -s "$home/data/paseo.pid" &&
supervisor=$(isolated "$node" -e '
const lock=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8"))
if(lock.desktopManaged!==true || !Number.isSafeInteger(lock.pid) || lock.pid<2 || lock.listen!==process.argv[2]) process.exit(1)
console.log(lock.pid)' "$home/data/paseo.pid" "$socket") &&
kill -0 "$supervisor"; then break; fi
  if [ "$(date +%s)" -ge "$limit" ]; then exit 1; fi
  sleep 4
done
cat "$home/window"
( isolated "$node" "$res/app.asar/node_modules/@getpaseo/cli/bin/paseo" --host "unix://$socket" ls -a --json ) >"$home/result.json" || exit 1
( isolated "$node" -e 'require("node:assert/strict").deepEqual(require(process.argv[1]),[])' "$home/result.json" ) || exit 1
window
echo "PASS visible desktop window and responsive desktop-managed daemon $supervisor"
window quit
trap - EXIT
limit=$(( $(date +%s) + 60 ))
while kill -0 "$pid" 2>/dev/null || kill -0 "$supervisor" 2>/dev/null || test -S "$socket"; do
  if [ "$(date +%s)" -ge "$limit" ]; then
    echo 'Desktop quit left a process or socket'
    ps -p "$pid,$supervisor" -o pid,ppid,state,comm || :
    if test -S "$socket"; then echo 'Daemon socket remains'; fi
    if test -f "$home/data/paseo.pid"; then echo 'Daemon lock remains'; fi
    grep -Ei 'before.quit|quit|terminated|disconnect' "$home/desktop.log" | tail -10 | cut -c1-180 || :
    exit 1
  fi
  sleep 2
done
wait "$pid"
echo 'PASS graceful desktop quit stopped its private daemon'
