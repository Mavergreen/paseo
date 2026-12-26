#!/usr/bin/env bats
# platform: host-agnostic
setup() {
  umask 022
  cd "$BATS_TEST_DIRNAME/.."
  ROOT="$BATS_TEST_TMPDIR/target volume"
  mkdir -p "$ROOT/usr/local/bin" "$ROOT/usr/local/mavergreen/openssl35"
  printf '#!/bin/sh\ntouch "$2/unlinked"\nexit 1\n' > "$ROOT/usr/local/bin/mavergreen"
  chmod +x "$ROOT/usr/local/bin/mavergreen"
  touch "$ROOT/usr/local/mavergreen/openssl35/mavergreen.plist"
}
@test "package refuses a missing bundle" {
  run env PASEO_APP="$ROOT/missing" sh packaging/macos/build_pkg.sh 1 "$ROOT/dist"
  [ "$status" -ne 0 ]
  [[ "$output" = *"missing app"* ]] || false
}
@test "generated preflight rejects replacement before running the link helper" {
  . build/msc.sh
  if ! sh "$SHIPYARD/product-name.sh" identifier paseo >/dev/null; then
    skip "needs Shipyard with Paseo registration"
  fi
  stage="$BATS_TEST_TMPDIR/stage"
  scripts="$BATS_TEST_TMPDIR/scripts"
  mkdir -p "$stage/usr/local/mavergreen/paseo/bin"
  cp packaging/macos/launcher "$stage/usr/local/mavergreen/paseo/bin/paseo"
  sh packaging/macos/preflight.sh preflight 1 > "$BATS_TEST_TMPDIR/original"
  # The synthetic volume has no WebKit. Isolate the collision check.
  interpreter=/usr/bin/python2.7
  [ -x "$interpreter" ] || interpreter=$(command -v python3)
  sed -e 's/^if ! _aqua_present; then$/if false; then/' \
      -e "s|/usr/bin/python2.7|$interpreter|" -e "s/^owner = 0$/owner = $(id -u)/" \
      "$BATS_TEST_TMPDIR/original" > "$BATS_TEST_TMPDIR/preflight"
  sh "$SHIPYARD/stage_product.sh" --stage "$stage" --product paseo --version 1 --name Paseo \
    --scripts-out "$scripts" --requires openssl35 --preflight-hook "$BATS_TEST_TMPDIR/preflight"
  for path in usr/local/mavergreen/bin/paseo 'Library/Application Support/Mavergreen/paseo-updater.app' \
      Library/LaunchAgents/dev.mavergreen.paseo-updatecheck.plist; do
    mkdir -p "$ROOT/${path%/*}"
    ln -s missing "$ROOT/$path"
    run sh "$scripts/preinstall" /x.pkg / "$ROOT/"
    [ "$status" -ne 0 ]
    [[ "$output" = *"already exists: $path"* ]] || { echo "$output"; false; }
    [ ! -e "$ROOT/unlinked" ]
    [ "$(readlink "$ROOT/$path")" = missing ]
    unlink "$ROOT/$path"
  done
}

@test "package requires a separate updater" {
  mkdir -p "$ROOT/app/Contents/Resources/bin"
  cp packaging/macos/launcher "$ROOT/app/Contents/Resources/bin/paseo"
  run env PASEO_APP="$ROOT/app" UPD_APP="" sh packaging/macos/build_pkg.sh 1 "$ROOT/dist"
  [ "$status" -ne 0 ]
  [[ "$output" = *"missing updater"* ]] || false
}

@test "stage the matching updater and daily agent, reject a stale build or wrong key" {
  . build/msc.sh
  home="$BATS_TEST_TMPDIR/fixture"
  mkdir -p "$home/packaging/macos" "$home/build" "$home/updater"
  cp packaging/macos/{build_pkg.sh,launcher,preinstall-hook.sh,preflight.sh,guard.py} "$home/packaging/macos/"
  cp packaging/paseo.requires "$home/packaging/"
  echo '@PASEO_DOMAIN@' > "$home/updater/reopen.sh"
  cp build/msc.sh "$home/build/"
  cat > "$home/packaging/macos/archive.sh" <<'ARCHIVE'
set -eu
mkdir -p "$3/usr/local/mavergreen/paseo/bin" "$3/Applications"
cp -R "$PASEO_APP" "$3/Applications/Mavericks Paseo.app"
printf '%s\n' "$1" > "$3/Applications/Mavericks Paseo.app/Contents/Resources/.paseo-managed"
printf 'fixture\n' > "$2"
ARCHIVE
  mkdir "$home/scripts"
  ln -s "$SHIPYARD/lib" "$home/scripts/lib"
  for script in product-name stage_product fetch_stevedore; do
    printf 'exec sh "%s/%s.sh" "$@"\n' "$SHIPYARD" "$script" > "$home/scripts/$script.sh"
  done
  export SHIPYARD_SCRIPTS="$home/scripts" MAVERGREEN_PRODUCT_NAMES="$home/names"
  sed '/^paseo /d' "$SHIPYARD/product-names" > "$home/names"
  echo 'paseo dev.mavergreen.paseo paseo-test' >> "$home/names"
  feed=$(sh "$SHIPYARD/product-name.sh" feed paseo)
  export PASEO_APP="$ROOT/app" UPD_APP="$ROOT/paseo-updater.app"
  mkdir -p "$PASEO_APP/Contents/Resources/bin" "$UPD_APP/Contents/MacOS" "$UPD_APP/Contents/Frameworks/Sparkle.framework"
  mkdir -p "$PASEO_APP/Contents/Resources/app.asar"
  touch "$PASEO_APP/Contents/Resources/app.asar/mavericks-lease-1-mavericks.2.cjs"
  cp packaging/macos/launcher "$PASEO_APP/Contents/Resources/bin/paseo"
  cp packaging/macos/launcher "$UPD_APP/Contents/MacOS/paseo-updater"
  cp packaging/macos/launcher "$UPD_APP/Contents/Frameworks/Sparkle.framework/Sparkle"
  echo 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=' > "$home/updater/ed25519_key.pub"
  cat > "$UPD_APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>dev.mavergreen.paseo.updater</string>
<key>CFBundleExecutable</key><string>paseo-updater</string>
<key>SUFeedURL</key><string>$feed</string>
<key>SUPublicEDKey</key><string>AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=</string>
<key>CFBundleShortVersionString</key><string>1-mavericks.2</string>
<key>CFBundleVersion</key><string>1.2</string>
</dict></plist>
PLIST
  # Stop after real Shipyard staging, before packaging the synthetic executables.
  echo 'exit 0' > "$home/scripts/assert_binary_compatible.sh"
  cat > "$home/scripts/check-pkg-linkage.sh" <<'SPY'
set -eu
stage=${5#=}
test -x "$stage/usr/local/mavergreen/paseo/libexec/reopen"
grep -Fx dev.mavergreen.paseo.updater "$stage/usr/local/mavergreen/paseo/libexec/reopen"
test ! -e "$stage/Applications/Mavericks Paseo.app/Contents/Resources/.launch-ready"
test -x "$stage/Library/Application Support/Mavergreen/paseo-updater.app/Contents/MacOS/paseo-updater"
grep -F -- '--background' "$stage/Library/LaunchAgents/dev.mavergreen.paseo-updatecheck.plist"
exit 73
SPY
  run env UPD_APP="" sh "$home/packaging/macos/build_pkg.sh" 1-mavericks.2 "$ROOT/dist"
  [ "$status" -eq 73 ]
  [ ! -e "$ROOT/dist/paseo-1-mavericks.2-macos-x86_64.tar.gz" ]
  run sh "$home/packaging/macos/build_pkg.sh" 1-mavericks.3 "$ROOT/dist"
  [ "$status" -eq 1 ]
  [[ "$output" = *CFBundleShortVersionString* ]] || false
  echo 'BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB=' > "$home/updater/ed25519_key.pub"
  run sh "$home/packaging/macos/build_pkg.sh" 1-mavericks.2 "$ROOT/dist"
  [ "$status" -eq 1 ]
  [[ "$output" = *SUPublicEDKey* ]] || false
  sed 's/paseo-test/paseo-other/' "$home/names" > "$home/other"
  run env MAVERGREEN_PRODUCT_NAMES="$home/other" sh "$home/packaging/macos/build_pkg.sh" 1-mavericks.2 "$ROOT/dist"
  [ "$status" -eq 1 ]
  [[ "$output" = *"was not built for paseo"* ]] || false
}
