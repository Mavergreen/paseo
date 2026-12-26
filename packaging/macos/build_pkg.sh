#!/bin/sh
# platform: host-agnostic
set -eu
version=${1:?usage: build_pkg.sh VERSION DIST_DIR}
dist=${2:?usage: build_pkg.sh VERSION DIST_DIR}
app=${PASEO_APP:-}
[ -d "$app" ] && [ ! -L "$app" ] && [ -x "$app/Contents/Resources/bin/paseo" ] ||
  { echo "missing app or CLI: $app" >&2; exit 1; }
here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../.." && pwd)
. "$repo/build/msc.sh"
requires=$(sed 's/^/--requires /' "$repo/packaging/paseo.requires")
id=$(sh "$SHIPYARD/product-name.sh" identifier paseo)
[ "$id" = dev.mavergreen.paseo ]
rel=$(sh "$SHIPYARD/product-name.sh" updater-app paseo)
updater=${UPD_APP:-"$(dirname "$app")/${rel##*/}"}
[ -d "$updater" ] && [ ! -L "$updater" ] ||
  { echo "missing updater: $updater" >&2; exit 1; }
work=$(mktemp -d "${TMPDIR:-/tmp}/paseo-pkg.XXXXXX")
trap 'rm -rf "$work"' EXIT
stage=$work/stage
prefix=$stage/usr/local/mavergreen/paseo
bundle="$stage/Applications/Mavericks Paseo.app"
archive="paseo-$version-macos-x86_64.tar.gz"
sh "$here/archive.sh" "$version" "$work/$archive" "$stage"
res="$bundle/Contents/Resources"
pty="$res/app/node_modules/node-pty/prebuilds/darwin-x64"
MAVERICKS_ALLOW_ARCHS=x86_64 sh "$SHIPYARD/assert_binary_compatible.sh" \
  "$bundle/Contents/MacOS/Paseo" "$res/node" "$res"/libnode.*.dylib "$pty/pty.node" "$pty/spawn-helper" \
  "$res/app/node_modules/@esbuild/darwin-x64/bin/esbuild" "$res/app/node_modules/esbuild/bin/esbuild"
mkdir -p "$prefix/libexec"
domain=$(sh "$SHIPYARD/product-name.sh" updater-bundle-id paseo)
[ "$domain" = dev.mavergreen.paseo.updater ]
sed "s/@PASEO_DOMAIN@/$domain/g" "$repo/updater/reopen.sh" > "$prefix/libexec/reopen"
chmod 755 "$prefix/libexec/reopen"
for phase in preflight preinstall postinstall; do
  sh "$here/preflight.sh" "$phase" "$version" > "$work/$phase"
done
sh "$SHIPYARD/stage_product.sh" --stage "$stage" --product paseo --name 'Paseo for Mavericks' \
  --version "$version" $requires --scripts-out "$work/scripts" \
  --preflight-hook "$work/preflight" --preinstall-hook "$work/preinstall" \
  --postinstall-hook "$work/postinstall" --updater-app "$updater"
contents="$stage/$rel/Contents"
exe=$(basename "$rel" .app)
stevedore=$(sh "$SHIPYARD/fetch_stevedore.sh")
check_field() {
  actual=$("$stevedore" plist get "$contents/Info.plist" "$1")
  [ -n "$2" ] && [ "$actual" = "$2" ] ||
    { echo "unexpected staged updater $1" >&2; exit 1; }
}
. "$SHIPYARD/lib/vercmp.sh"
check_field CFBundleIdentifier "$(sh "$SHIPYARD/product-name.sh" updater-bundle-id paseo)"
check_field CFBundleExecutable "$exe"
check_field SUFeedURL "$(sh "$SHIPYARD/product-name.sh" feed paseo)"
check_field SUPublicEDKey "$(cat "$repo/updater/ed25519_key.pub")"
check_field CFBundleShortVersionString "$version"
check_field CFBundleVersion "$(comparison_key "$version")"
module="$res/app.asar/mavericks-lease-$version.cjs"
[ -f "$module" ] && [ ! -L "$module" ] || { echo "missing launch guard for $version" >&2; exit 1; }
printf '%s\n' "$version" | cmp - "$res/.paseo-managed"
[ -x "$contents/MacOS/$exe" ] && [ -x "$contents/Frameworks/Sparkle.framework/Sparkle" ] ||
  { echo "incomplete staged updater" >&2; exit 1; }
MAVERICKS_ALLOW_ARCHS=x86_64 sh "$SHIPYARD/assert_binary_compatible.sh" "$contents/MacOS/$exe"
sh "$SHIPYARD/check-pkg-linkage.sh" --repo "$repo" --plist "$prefix/mavergreen.plist" "=$stage"
sh "$SHIPYARD/build_component_pkg.sh" --root "$stage" --identifier "$id" --version "$version" \
  --install-location / --scripts "$work/scripts" --out "$work/component.pkg"
sh "$SHIPYARD/set_install_floor.sh" --identifier "$id" --title "Paseo for Mavericks $version" \
  --component "$work/component.pkg" --out "$work/paseo.pkg" --require-scripts --host-arch x86_64
sh "$SHIPYARD/assert_pkg_installs_in_place.sh" "$work/paseo.pkg"
mkdir -p "$dist"
mv "$work/$archive" "$dist/$archive"
mv "$work/paseo.pkg" "$dist/paseo-$version.pkg"
