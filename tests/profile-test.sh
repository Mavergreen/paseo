#!/bin/sh
# platform: host-agnostic
set -eu
[ "$#" -gt 0 ] || exit 77
offline=$(cd "$(dirname "$0")" && pwd)/lib/offline.sh
res=$(CDPATH= cd "${1:?pass converted app}/Contents/Resources" && pwd)
cd "$(dirname "$0")/.."
home=$(mktemp -d "${TMPDIR:-/tmp}/profile.XXXXXXXX")
home=$(cd "$home" && pwd -P)
trap 'rm -rf "$home"' EXIT
if grep -r -F '.paseo-mavericks' packaging build; then exit 1; fi
cmp packaging/paseo "$res/bin/paseo"
mkdir -p "$home/.paseo-mavericks" "$home/.paseo" "$home/explicit home" "$home/test app/bin"
printf '%s\n' '{"version":1,"agents":{"idleRuntimeCleanup":false}}' >"$home/original"
for dir in '.paseo-mavericks' '.paseo' 'explicit home'; do
  cp "$home/original" "$home/$dir/config.json"
done
cp "$res/bin/paseo" "$home/test app/bin/"
ln -s 'test app/bin/paseo' "$home/linked"
cat >"$home/test app/node" <<'SH'
#!/bin/sh
set -eu
test "$1" = "$HOME/test app/app.asar/node_modules/@getpaseo/cli/bin/paseo"
test "$2" = 'two words'
test "$PASEO_CLI" = "$HOME/test app/bin/paseo"
exec "$HOST_NODE" --input-type=module - <<'JS'
import assert from 'node:assert/strict'
import { pathToFileURL } from 'node:url'
const server = process.env.RES+'/app/node_modules/@getpaseo/server/dist/server/server/'
const {resolvePaseoHome} = await import(pathToFileURL(server+'paseo-home.js'))
const {loadConfig} = await import(pathToFileURL(server+'config.js'))
assert.equal(resolvePaseoHome(), process.env.EXPECT)
assert.equal(loadConfig(resolvePaseoHome()).idleRuntimeCleanup, false)
JS
SH
chmod 755 "$home/test app/node"
run_profile() {
  expected=$1
  shift
  env -i HOME="$home" PATH=/usr/bin:/bin HOST_NODE="$(command -v node)" RES="$res" EXPECT="$expected" "$@" \
    /bin/sh "$offline" "$home/linked" 'two words'
}
run_profile "$home/.paseo"
run_profile "$home/explicit home" PASEO_HOME="$home/explicit home"
for dir in '.paseo-mavericks' '.paseo' 'explicit home'; do
  cmp "$home/original" "$home/$dir/config.json"
done
grep -q 'keepRunningAfterQuit: false' "$res/app/dist/settings/desktop-settings.js"
echo 'PASS profile defaults, explicit home and sentinel preservation'
