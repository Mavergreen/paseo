#!/bin/sh
# platform: macOS-only -- disposable Mavericks VM only
set -eu
sh tests/fixtures/check-guest-mode.sh --disposable-stock-guest "${1:-}" || exit $?
test "$(sw_vers -productVersion)" = 10.9.5
pkg="dist/paseo-${PASEO_EXPECT_VERSION:?}.pkg"
test -s "$pkg"
test ! -e /private/tmp/paseo-stock-passed
test ! -L /private/tmp/paseo-stock-passed
sudo -n true
if pkgutil --pkg-info Wowfunhappy.AquaWebKitFrameworks; then exit 1; fi
absent() {
  for path in '/Applications/Mavericks Paseo.app' /usr/local/mavergreen/paseo /usr/local/mavergreen/bin/paseo \
    '/Library/Application Support/Mavergreen/paseo-updater.app' /Library/LaunchAgents/dev.mavergreen.paseo-updatecheck.plist; do
    if [ -e "$path" ] || [ -L "$path" ]; then echo "Unexpected $path"; exit 1; fi
  done
  if pkgutil --pkg-info dev.mavergreen.paseo; then exit 1; fi
}
absent
sh tests/qualify-archive.sh "dist/paseo-$PASEO_EXPECT_VERSION-macos-x86_64.tar.gz" "$PASEO_EXPECT_VERSION"
sh deps/install.sh
for name in openssl35 libcxx22; do test -f "/usr/local/mavergreen/$name/mavergreen.plist"; done
absent
log=$(mktemp /private/tmp/paseo-install.XXXXXXXX)
trap 'rm -f "$log"' EXIT
start=$(sudo stat -f %z /var/log/install.log)
if sudo installer -dumplog -pkg "$pkg" -target / >"$log" 2>&1; then
  echo 'Unexpected install on stock Mavericks'
  exit 1
fi
sudo tail -c "+$((start + 1))" /var/log/install.log >>"$log"
grep -F './preinstall: Install AquaWebKit on the target volume' "$log" || { tail -40 "$log"; exit 1; }
absent
echo 'PASS stock guest refused missing AquaWebKit and left Paseo absent'
shasum -a 256 "$pkg" >/private/tmp/paseo-stock-passed
