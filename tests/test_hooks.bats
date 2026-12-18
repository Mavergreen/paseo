#!/usr/bin/env bats
# platform: host-agnostic
setup() {
  ROOT="$BATS_TEST_TMPDIR/other volume"
  framework="$ROOT/System/Library/Frameworks/WebKit.framework"
  mkdir -p "$framework/Versions/A"
  ln -s A "$framework/Versions/Current"
  ln -s Versions/Current/WebKit "$framework/WebKit"
  printf '%s\n' '_OBJC_CLASS_$_WKWebView' WKAquaWebKitLayerHostingView > "$framework/Versions/A/WebKit"
  touch "$ROOT/receipt"
}
probe() {
  _updater='Library/Application Support/Mavergreen/paseo-updater.app'
  _agent=dev.mavergreen.paseo-updatecheck
  file() {
    if [ -f "$ROOT/text" ]; then echo ASCII; else echo 'Mach-O 64-bit x86_64 dynamically linked shared library'; fi
  }
  pkgutil() {
    [ "$#" = 4 ] && [ "$1" = --volume ] && [ "$2" = "$ROOT/" ] &&
    [ "$3" = --pkg-info ] && [ "$4" = Wowfunhappy.AquaWebKitFrameworks ] &&
    [ -f "$ROOT/receipt" ]
  }
  . "$BATS_TEST_DIRNAME/../packaging/macos/preinstall-hook.sh"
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
