#!/bin/sh
# platform: macOS-only -- disposable guest Aqua session only
set -eu
sh tests/fixtures/check-guest-mode.sh --disposable-aqua-guest "${1:-}" || exit $?
if [ "$1" = --disposable-release-guest ]; then
  case "${2:-default}" in default|standalone) ;; *) exit 77 ;; esac
fi
test -f /private/tmp/paseo-stock-passed
test "$(sw_vers -productVersion)" = 10.9.5
test "$(id -un)" = vagrant
test "$(launchctl managername)" = Aqua
sudo /sbin/pfctl -si | grep 'Status: Enabled'
sudo /sbin/pfctl -sr | sudo cmp - /var/root/paseo-pf.rules
app='/Applications/Mavericks Paseo.app/Contents'
scenario=${2:-default}
if [ "$scenario" = standalone ]; then
  PASEO_EXPECT_VERSION=${3:?expected archive version}
  archive=$(mktemp -d /private/tmp/standalone.XXXXXXXX)
  tar -xzf "dist/paseo-${PASEO_EXPECT_VERSION:?}-macos-x86_64.tar.gz" -C "$archive"
  app="$archive/paseo-$PASEO_EXPECT_VERSION/Mavericks Paseo.app/Contents"
  test ! -e "$app/Resources/.paseo-managed"
  test ! -L "$app/Resources/openssl35"
  test ! -L "$app/Resources/libcxx22"
  scenario=default
fi
res="$app/Resources"
exe="$app/MacOS/Paseo"
node="$res/node"
umask 077
home=$(mktemp -d /private/tmp/qXXXXXXXX)
socket=$home/probe.sock
mkdir "$home/data" "$home/userData"
cat >"$home/data/config.json" <<JSON
{"version":1,"daemon":{"listen":"$socket","relay":{"enabled":false},"mcp":{"enabled":false}},
 "features":{"dictation":{"enabled":false},"voiceMode":{"enabled":false},"webUi":{"enabled":false}}}
JSON
for tool in claude codex pi gemini agy opencode; do
  if command -v "$tool" >/dev/null 2>&1; then echo "Unexpected provider $tool"; exit 1; fi
done
sed '/^[(]allow process-exec/d' tests/fixtures/daemon.sb >"$home/profile"
echo '(allow process-exec (literal (param "DESKTOP")) (literal (param "NODE")) (literal "/usr/sbin/scutil") (literal "/usr/bin/pgrep"))' >>"$home/profile"
isolated() {
  exec env -i PASEO_ELECTRON_USER_DATA_DIR="$home/userData" HOME="$home" PASEO_HOME="$home/data" TMPDIR="$home" SHELL=/bin/sh PATH=/usr/bin:/bin:/usr/sbin:/sbin \
    /usr/bin/sandbox-exec -D HOME="$home" -D NODE="$node" -D DESKTOP="$exe" -f "$home/profile" "$@"
}
( isolated "$node" tests/fixtures/socket-probe.cjs ) || exit 1
test ! -S "$socket"
test ! -e "$home/data/paseo.pid"
echo "Testing desktop lifecycle ${2:-default}"
pid=
supervisor=
worker=
identity=
owner=managed
window() { /usr/bin/python -E -s tests/fixtures/window.py "$pid" "$@"; }
run_node() ( isolated "$node" "$@" )
cli() { run_node "$res/app.asar/node_modules/@getpaseo/cli/bin/paseo" "$@"; }
settings() { run_node tests/fixtures/persistence.cjs "$res" "$@"; }
approval() { run_node tests/fixtures/approval-client.mjs "$@"; }
desktop_client() { run_node tests/fixtures/desktop-client.mjs "$@"; }
diagnose() {
  echo "Failure in $scenario desktop=${pid:-none} supervisor=${supervisor:-none} worker=${worker:-none}"
  if [ -f "$home/desktop.log" ]; then
    grep -Ei 'error|failed|exception|denied|not permitted|crash|cannot|unsupported' "$home/desktop.log" | tail -10 | cut -c1-160 || :
  fi
  test ! -f "$home/window" || cat "$home/window"
  test ! -f "$home/data/paseo.pid" || echo 'Paseo lock present'
  test ! -S "$socket" || echo 'Paseo socket present'
  if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then window quit || :; sleep 3; fi
  if [ -n "$identity" ] && [ "$(read_identity)" = "$identity" ]; then
    cli daemon stop --home "$home/data" || :
  fi
}
trap diagnose EXIT
read_identity() {
  test -S "$socket" && test -s "$home/data/paseo.pid" || return 1
  run_node -e '
const lock=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8"))
if ((lock.desktopManaged===true)!==(process.argv[3]==="managed") ||
    !Number.isSafeInteger(lock.pid) || lock.pid<2 || lock.listen!==process.argv[2] ||
    !lock.startedAt || !lock.serverId) process.exit(1)
console.log(lock.pid, lock.startedAt, lock.serverId)' "$home/data/paseo.pid" "$socket" "$owner"
}
worker_pid() {
  ps -axo pid=,ppid= | awk -v parent="$supervisor" '$2==parent {print $1; n++} END {if (n!=1) exit 1}'
}
remember() {
  identity=$(read_identity)
  supervisor=${identity%% *}
  worker=$(worker_pid)
  inode=$(stat -f %i "$socket")
  echo "Observed $owner supervisor $supervisor worker $worker socket $inode"
}
same_instance() {
  test "$(read_identity)" = "$identity"
  kill -0 "$supervisor"
  kill -0 "$worker"
  test "$(worker_pid)" = "$worker"
  test "$(stat -f %i "$socket")" = "$inode"
}
launch() {
  isolated "$exe" >"$home/desktop.log" 2>&1 &
  pid=$!
  limit=$(( $(date +%s) + 120 ))
  while :; do
    kill -0 "$pid"
    if window >"$home/window" 2>&1 && read_identity >/dev/null; then break; fi
    if [ "$(date +%s)" -ge "$limit" ]; then exit 1; fi
    sleep 4
  done
  cat "$home/window"
  if [ -z "$identity" ]; then remember; fi
  same_instance
  cli --host "unix://$socket" ls -a --json >"$home/result.json"
  run_node -e 'const a=require("node:assert/strict"); const rows=require(process.argv[1]); a(Array.isArray(rows)); if(process.argv[2]==="default")a.deepEqual(rows,[])' "$home/result.json" "$scenario"
  window
  if [ "$scenario" != default ]; then desktop_client present; fi
  echo "PASS visible desktop window and responsive $owner daemon $supervisor"
}
stopped() {
  limit=$(( $(date +%s) + 60 ))
  while kill -0 "$supervisor" 2>/dev/null || kill -0 "$worker" 2>/dev/null || test -S "$socket"; do
    if [ "$(date +%s)" -ge "$limit" ]; then
      ps -p "$worker,$supervisor" -o pid,ppid,state,comm || :
      echo 'Daemon shutdown left a process or socket'
      exit 1
    fi
    sleep 2
  done
}
quit_gui() {
  window quit
  limit=$(( $(date +%s) + 60 ))
  while kill -0 "$pid" 2>/dev/null; do
    if [ "$(date +%s)" -ge "$limit" ]; then echo 'Desktop failed to quit'; exit 1; fi
    sleep 2
  done
  wait "$pid"
  pid=
  if [ "$1" = stop ]; then
    stopped
    echo 'PASS graceful desktop quit stopped its private daemon'
  else
    sleep 2
    same_instance
    desktop_client absent
    echo "PASS desktop quit left $owner worker $worker running"
  fi
}
guard() {
  sh tests/fixtures/upgrade-guard.sh --disposable-provisioned-guest \
    "dist/paseo-$(cat UPSTREAM_VERSION)-mavericks.1.pkg" "dist/paseo-$(cat UPSTREAM_VERSION)-mavericks.2.pkg" \
    "$pid" "$worker" "$1" "$home/data/config.json" "$home/userData/desktop-settings.json"
  same_instance
}
case "$scenario" in
  default)
    launch
    quit_gui stop
    ;;
  persistence)
    settings set true
    launch
    settings check true
    quit_gui keep
    launch
    settings check true
    guard -
    quit_gui keep
    ;;
  upgrades)
    settings set true
    cp "$home/userData/desktop-settings.json" "$home/before"
    cp "$home/data/config.json" "$home/config"
    base=$(cat UPSTREAM_VERSION)
    . tests/fixtures/next-paseo.version
    for candidate in "$base-mavericks.2" "$VERSION-mavericks.1"; do
      sudo -n installer -dumplog -pkg "dist/paseo-$candidate.pkg" -target / || exit 1
      cmp "$home/before" "$home/userData/desktop-settings.json"
      cmp "$home/config" "$home/data/config.json"
      test "$(cat "$res/.paseo-managed")" = "$candidate"
      test "$(cat "$res/.launch-ready")" = "$candidate"
      test "$(/usr/libexec/PlistBuddy -c 'Print :version' /usr/local/mavergreen/paseo/mavergreen.plist)" = "$candidate"
      settings check true
      cli --version | grep -F "${candidate%-mavericks.*}"
      identity=
      launch
      settings check true
      quit_gui keep
      cli daemon stop --home "$home/data"
      stopped
      echo "PASS idle upgrade and relaunch $candidate"
      cp "$home/userData/desktop-settings.json" "$home/before"
      cp "$home/data/config.json" "$home/config"
    done
    start=$(sudo -n stat -f %z /var/log/install.log)
    if sudo -n installer -dumplog -pkg "dist/paseo-$base-mavericks.1.pkg" -target / >"$home/refusal" 2>&1; then
      echo 'Unexpected downgrade'
      exit 1
    fi
    sudo -n tail -c "+$((start + 1))" /var/log/install.log >>"$home/refusal"
    grep -F 'Mavericks Paseo: requires a newer version' "$home/refusal"
    test "$(cat "$res/.paseo-managed")" = "$VERSION-mavericks.1"
    cli --version | grep -F "$VERSION"
    trap - EXIT
    echo 'PASS guarded downgrade refusal'
    exit 0
    ;;
  control|pending|external-true|external-false)
    choice=true
    approval init
    case "$scenario" in
      external-*)
        owner=external
        choice=${scenario#external-}
        cli daemon start --home "$home/data" --timeout 90
        remember
        ;;
    esac
    settings set "$choice"
    launch
    settings check "$choice"
    approval blocked
    fixture=$(cat "$home/fixture.pid")
    if [ "$scenario" != control ]; then
      quit_gui keep
      launch
    fi
    approval pending
    approval check
    if [ "$scenario" = pending ]; then
      guard "$fixture"
      approval check
    fi
    if [ "$scenario" != control ]; then
      quit_gui keep
      launch
      settings check "$choice"
      approval check
    fi
    approval verify
    same_instance
    quit_gui keep
    ;;
  *) exit 64 ;;
esac
if [ "$scenario" != default ]; then
  same_instance
  cli daemon stop --home "$home/data"
  stopped
  if [ -f "$home/fixture.pid" ]; then
    if kill -0 "$fixture" 2>/dev/null; then echo 'Fixture survived shutdown'; exit 1; fi
  fi
fi
trap - EXIT
echo "PASS desktop lifecycle ${2:-default}"
