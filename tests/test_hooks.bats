#!/usr/bin/env bats
# platform: host-agnostic
setup() {
  umask 022
  ROOT="$BATS_TEST_TMPDIR/other volume"
  framework="$ROOT/System/Library/Frameworks/WebKit.framework"
  mkdir -p "$framework/Versions/A"
  ln -s A "$framework/Versions/Current"
  ln -s Versions/Current/WebKit "$framework/WebKit"
  printf '%s\n' '_OBJC_CLASS_$_WKWebView' WKAquaWebKitLayerHostingView > "$framework/Versions/A/WebKit"
  touch "$ROOT/receipt"
  cd "$BATS_TEST_DIRNAME/.."
  . build/msc.sh
  export MAVERGREEN_PRODUCT_NAMES="$ROOT/names"
  sed '/^paseo /d' "$SHIPYARD/product-names" > "$ROOT/names"
  echo 'paseo dev.mavergreen.paseo paseo' >> "$ROOT/names"
  interpreter=/usr/bin/python2.7
  [ -x "$interpreter" ] || interpreter=$(command -v python3)
}
probe() {
  file() {
    if [ -f "$ROOT/text" ]; then echo ASCII; else echo 'Mach-O 64-bit x86_64 dynamically linked shared library'; fi
  }
  pkgutil() {
    [ "$#" = 4 ] && [ "$1" = --volume ] && [ "$2" = "$ROOT/" ] &&
    [ "$3" = --pkg-info ] && [ "$4" = Wowfunhappy.AquaWebKitFrameworks ] &&
    [ -f "$ROOT/receipt" ]
  }
  sh packaging/macos/preflight.sh "${1:-preflight}" "${2:-1-mavericks.2}" > "$ROOT/hook" || exit 1
  sed -e "s|/usr/bin/python2.7|$interpreter|" -e "s/^owner = 0$/owner = $(id -u)/" "$ROOT/hook" > "$ROOT/probe"
  . "$ROOT/probe"
}
refused() {
  run probe
  [ "$status" -ne 0 ]
  [[ "$output" = *https://github.com/Wowfunhappy/WebKit/releases* ]] || false
}
@test "alternate volume with receipt and framework" { run probe; [ "$status" = 0 ]; }
@test "absent target receipt despite host installation" { mv "$ROOT/receipt" "$ROOT/old"; refused; }
@test "stale receipt and missing binary" { mv "$framework/Versions/A/WebKit" "$ROOT/old"; refused; }
@test "stock framework despite stale receipt" { echo stock > "$framework/Versions/A/WebKit"; refused; }
@test "framework pointing to host" {
  mv "$framework/Versions/A" "$ROOT/old"
  ln -s "$ROOT/old" "$framework/Versions/A"
  refused
}
@test "existing app, prefix or command blocks replacement" {
  for path in 'Applications/Mavericks Paseo.app' usr/local/mavergreen/paseo usr/local/mavergreen/bin/paseo \
    'Library/Application Support/Mavergreen/paseo-updater.app' Library/LaunchAgents/dev.mavergreen.paseo-updatecheck.plist; do
    mkdir -p "$ROOT/${path%/*}"
    ln -s missing "$ROOT/$path"
    run probe
    [ "$status" -ne 0 ]
    [ -L "$ROOT/$path" ]
    unlink "$ROOT/$path"
  done
}
@test "text containing framework symbols" { touch "$ROOT/text"; refused; }
@test "unrelated WebKit with WKWebView" { echo '_OBJC_CLASS_$_WKWebView' > "$framework/Versions/A/WebKit"; refused; }
@test "broken Current link with trailing newline" {
  unlink "$framework/Versions/Current"
  ln -s $'A\n' "$framework/Versions/Current"
  refused
}
managed() {
  prefix="$ROOT/usr/local/mavergreen/paseo"
  app="$ROOT/Applications/Mavericks Paseo.app"
  res="$app/Contents/Resources"
  up="$ROOT/Library/Application Support/Mavergreen/paseo-updater.app"
  agent="$ROOT/Library/LaunchAgents/dev.mavergreen.paseo-updatecheck.plist"
  lease="$res/.launch-ready"
  mkdir -p "$res/app.asar" "$res/runtime"
  ln -s app.asar "$res/app"
  touch "$res/runtime/bootstrap.js"
  for entry in dist/main.js dist/daemon/node-entrypoint-runner.js \
      node_modules/@getpaseo/cli/bin/paseo node_modules/@getpaseo/cli/dist/index.js \
      node_modules/@getpaseo/server/dist/scripts/supervisor-entrypoint.js \
      node_modules/@getpaseo/server/dist/server/server/daemon-worker.js; do
    mkdir -p "$res/app.asar/${entry%/*}"
    touch "$res/app.asar/$entry"
  done
  touch "$res/app.asar/mavericks-lease-1-mavericks.1.cjs"
  mkdir -p "$res/bin" "$app/Contents/MacOS" "$prefix/bin" "$prefix/libexec" "$prefix/../bin" \
    "$up/Contents/MacOS" "${agent%/*}"
  touch "$res/bin/paseo" "$res/node" "$app/Contents/MacOS/Paseo" "$up/Contents/MacOS/paseo-updater" "$prefix/libexec/reopen"
  chmod 755 "$res/bin/paseo" "$res/node" "$app/Contents/MacOS/Paseo" "$up/Contents/MacOS/paseo-updater" "$prefix/libexec/reopen"
  ln -s ../paseo/bin/paseo "$prefix/../bin/paseo"
  ln -s "${res#"$ROOT"}/bin/paseo" "$prefix/bin/paseo"
  requires=${1:-openssl35>=1 libcxx22>=1}
  for entry in $requires; do
    ln -s "/usr/local/mavergreen/${entry%%>=*}" "$res/${entry%%>=*}"
  done
  printf '%s\n' 1-mavericks.1 > "$res/.paseo-managed"
  cp "$res/.paseo-managed" "$lease"
  python3 - "$prefix" "$app" "$up" "$agent" "$ROOT" $requires <<'PY'
import sys, plistlib
prefix, app, up, agent, root = sys.argv[1:6]
def write(path, **fields):
    with open(path, 'wb') as f:
        plistlib.dump(fields, f)
identifier = 'dev.mavergreen.paseo'
write(prefix+'/mavergreen.plist', identifier=identifier, product='paseo', version='1-mavericks.1',
      outside=[p[len(root)+1:] for p in (app, up, agent)], replaces={}, generated=[],
      group='paseo', line='', requires=sys.argv[6:], **{'exports-exclude': []})
write(app+'/Contents/Info.plist', CFBundleIdentifier=identifier)
write(up+'/Contents/Info.plist', CFBundleIdentifier=identifier+'.updater', CFBundleShortVersionString='1-mavericks.1')
write(agent, Label=identifier+'-updatecheck', ProgramArguments=[up[len(root):]+'/Contents/MacOS/paseo-updater', '--background'])
PY
}
@test "managed upgrade checks without changing launch state, then closes the gate" {
  managed
  run probe
  [ "$status" = 0 ]
  [ -f "$lease" ]
  unlink "$prefix/../bin/paseo"
  run probe preinstall
  [ "$status" = 0 ]
  [ ! -e "$lease" ]
  run probe
  [ "$status" -ne 0 ]
}
@test "a release that required openssl35 alone can upgrade but not install" {
  managed openssl35
  run probe
  [ "$status" = 0 ]
  unlink "$lease"
  run probe postinstall 1-mavericks.1
  [ "$status" -ne 0 ]
  [[ "$output" = *"unknown manifest"* ]] || false
}
@test "an unknown requirement or a foreign library link refuses replacement" {
  managed
  cp "$prefix/mavergreen.plist" "$ROOT/manifest"
  sed 's/libcxx22/other/' "$ROOT/manifest" > "$prefix/mavergreen.plist"
  run probe
  [ "$status" -ne 0 ]
  [[ "$output" = *"unknown manifest"* ]] || false
  cp "$ROOT/manifest" "$prefix/mavergreen.plist"
  unlink "$res/libcxx22"
  ln -s /foreign "$res/libcxx22"
  run probe
  [ "$status" -ne 0 ]
  [[ "$output" = *"foreign link"* ]] || false
}
@test "live shared lock refuses preflight and a launch after preflight refuses preinstall" {
  managed
  run probe
  [ "$status" = 0 ]
  python3 - "$lease" "$ROOT" <<'PY' &
import fcntl, sys, os, time
with open(sys.argv[1]) as f:
    fcntl.flock(f, fcntl.LOCK_SH)
    open(sys.argv[2]+'/locked','w').close()
    for i in range(500):
        if os.path.exists(sys.argv[2]+'/done'):
            break
        time.sleep(.02)
PY
  holder=$!
  for i in {1..100}; do [ -e "$ROOT/locked" ] && break; sleep .02; done
  [ -e "$ROOT/locked" ]
  run probe
  [ "$status" -ne 0 ]
  [[ "$output" = *"in use"* ]] || false
  unlink "$prefix/../bin/paseo"
  run probe preinstall
  touch "$ROOT/done"
  wait "$holder"
  [ "$status" -ne 0 ]
  [[ "$output" = *"in use"* ]] || false
  [ -f "$lease" ]
}
@test "missing, symlinked, untrusted or stale guard refuses replacement" {
  managed
  mv "$lease" "$ROOT/old"
  run probe
  [ "$status" -ne 0 ]
  ln -s "$ROOT/old" "$lease"
  run probe
  [ "$status" -ne 0 ]
  unlink "$lease"
  mv "$ROOT/old" "$lease"
  chmod 666 "$lease"
  run probe
  [ "$status" -ne 0 ]
  chmod 644 "$lease"
  echo stale > "$lease"
  run probe
  [ "$status" -ne 0 ]
}
@test "same version, downgrade, unknown bundle and writable parent fail closed" {
  managed
  for version in 1-mavericks.1 1-mavericks.0; do
    run probe preflight "$version"
    [ "$status" -ne 0 ]
    [[ "$output" = *"requires a newer version"* ]] || false
  done
  chmod 777 "$res"
  run probe
  [ "$status" -ne 0 ]
  chmod 755 "$res"
  sed -i.bak 's/Mavericks Paseo.app/Other.app/' "$prefix/mavergreen.plist"
  run probe
  [ "$status" -ne 0 ]
  [ -f "$lease" ]
}
@test "postinstall only publishes the installed version once" {
  managed
  unlink "$lease"
  run probe postinstall
  [ "$status" -ne 0 ]
  [ ! -e "$lease" ]
  run probe postinstall 1-mavericks.1
  [ "$status" = 0 ]
  cmp "$lease" "$res/.paseo-managed"
  run probe postinstall 1-mavericks.1
  [ "$status" -ne 0 ]
}
@test "unknown prefix contents, foreign links or mismatched marker preserve readiness" {
  managed
  touch "$prefix/bin/extra"
  run probe
  [ "$status" -ne 0 ]
  unlink "$prefix/bin/extra"
  unlink "$prefix/../bin/paseo"
  ln -s /foreign "$prefix/../bin/paseo"
  run probe
  [ "$status" -ne 0 ]
  unlink "$prefix/../bin/paseo"
  echo 1-mavericks.2 > "$res/.paseo-managed"
  run probe preinstall
  [ "$status" -ne 0 ]
  [ -e "$lease" ]
}
@test "symlinked parent blocks even a first installation" {
  mkdir -p "$ROOT/usr" "$ROOT/other"
  ln -s "$ROOT/other" "$ROOT/usr/local"
  run probe
  [ "$status" -ne 0 ]
}
