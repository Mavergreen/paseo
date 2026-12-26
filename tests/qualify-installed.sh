#!/bin/sh
# platform: macOS-only -- disposable CI guest after stock rejection
set -eu
sh tests/fixtures/check-guest-mode.sh --disposable-provisioned-guest "${1:-}" || exit $?
test "$(sw_vers -productVersion)" = 10.9.5
pkg="dist/paseo-${PASEO_EXPECT_VERSION:?}.pkg"
test -s /private/tmp/paseo-stock-passed
shasum -a 256 "$pkg" | cmp - /private/tmp/paseo-stock-passed
. components/aquawebkit/version
echo "$SHA256  deps/Aqua.WebKit.dmg" | shasum -a 256 -c - || exit 1
DMG=deps/Aqua.WebKit.dmg
MNT="$(mktemp -d "${TMPDIR:-/tmp}/aquawebkit.XXXXXX")"
CHOICES="$MNT.choices.plist"
trap 'hdiutil detach -quiet "$MNT" 2>/dev/null || true; rm -f "$CHOICES"' EXIT
hdiutil attach -quiet -nobrowse -readonly -mountpoint "$MNT" "$DMG"
cat > "$CHOICES" <<'XML'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><array>
<dict><key>attributeSetting</key><integer>0</integer><key>choiceAttribute</key><string>selected</string><key>choiceIdentifier</key><string>installer_choice_2</string></dict>
<dict><key>attributeSetting</key><integer>0</integer><key>choiceAttribute</key><string>selected</string><key>choiceIdentifier</key><string>installer_choice_3</string></dict>
<dict><key>attributeSetting</key><integer>0</integer><key>choiceAttribute</key><string>selected</string><key>choiceIdentifier</key><string>installer_choice_4</string></dict>
</array></plist>
XML
sudo installer -pkg "$MNT/Install Aqua WebKit.pkg" -target / -applyChoiceChangesXML "$CHOICES"
defaults read /System/Library/Frameworks/WebKit.framework/Resources/Info CFBundleVersion
hdiutil detach -quiet "$MNT"
rm -f "$CHOICES"
trap - EXIT
pkgutil --pkg-info Wowfunhappy.AquaWebKitFrameworks
sudo installer -dumplog -pkg "$pkg" -target / || exit 1
sh tests/smoke-mavericks.sh || exit 1
res='/Applications/Mavericks Paseo.app/Contents/Resources'
test "$(cat "$res/.paseo-managed")" = "$PASEO_EXPECT_VERSION"
for name in openssl35 libcxx22; do
  test "$(readlink "$res/$name")" = "/usr/local/mavergreen/$name"
done
test ! -e /usr/local/mavergreen/node24
record=$(mktemp /private/tmp/paseo-original.XXXXXXXX)
log=$(mktemp /private/tmp/paseo-replacement.XXXXXXXX)
trap 'rm -f "$record" "$log"' EXIT
shasum -a 256 "$res/node" "$res"/libnode.*.dylib "$res/.paseo-managed" /usr/local/mavergreen/bin/paseo >"$record"
start=$(sudo stat -f %z /var/log/install.log)
if sudo installer -dumplog -pkg "$pkg" -target / >"$log" 2>&1; then
  echo 'Unexpected replacement of installed Paseo'
  exit 1
fi
sudo tail -c "+$((start + 1))" /var/log/install.log >>"$log"
grep -F './preinstall: Mavericks Paseo: requires a newer version' "$log" || { tail -40 "$log"; exit 1; }
shasum -a 256 -c "$record"
sh tests/smoke-mavericks.sh || exit 1
echo 'PASS installation and guarded same-version refusal'
