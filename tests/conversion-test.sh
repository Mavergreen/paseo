#!/bin/sh
# platform: host-agnostic
set -eu
cd "$(dirname "$0")/.."
node <<'JS'
const assert = require('node:assert/strict')
const { prepare } = require('./packaging/asar.cjs')
const { replaceOnce } = require('./packaging/desktop.cjs')
function archive(name, item) {
  const root = { files: {} }
  let dir = root
  const parts = name.split('/')
  const leaf = parts.pop()
  for (const key of parts) dir = dir.files[key] = { files: {} }
  dir.files[leaf] = item
  return { header: root, archivePath: 'no-such.asar', baseOffset: 0 }
}
const server = 'node_modules/@getpaseo/server/'
const known = archive(server+'AGENTS.md', { link: server+'CLAUDE.md' })
const files = known.header.files.node_modules.files['@getpaseo'].files.server.files
files['CLAUDE.md'] = { size: 5, offset: '0' }
prepare(known, 5)
assert.deepEqual(files['AGENTS.md'], files['CLAUDE.md'])
const missing = 'node_modules/@anthropic-ai/claude-agent-sdk-darwin-x64/claude'
const absent = archive(missing, { unpacked: true, size: 1 })
prepare(absent, 5)
assert.deepEqual(absent.header.files.node_modules.files['@anthropic-ai'].files['claude-agent-sdk-darwin-x64'].files, {})
for (const name of ['unexpected', 'node_modules/node-pty/prebuilds/linux-x64/extra'])
  assert.throws(() => prepare(archive(name, { unpacked: true, size: 2 }), 5), /missing/)
assert.throws(() => prepare(archive('../escape', {}), 5), /component/)
assert.throws(() => prepare(archive(server+'AGENTS.md', {link:'../escape'}), 5), /link/)
assert.throws(() => prepare(archive('short', {size:6, offset:'0'}), 5), /extent/)
for (const source of ['missing', 'anchor anchor'])
  assert.throws(() => replaceOnce(source, 'anchor', 'edit'), /anchor/)
assert.equal(replaceOnce('one anchor', 'anchor', 'edit'), 'one edit')
console.log('PASS archive validation and desktop patch guards')
JS

[ "$#" -gt 0 ] || exit 0
inputs=$(cd "$1" && pwd)
runtimes=$(cd "$2" && pwd)
dir=$(mktemp -d "${TMPDIR:-/tmp}/conversion.XXXXXXXX")
trap 'rm -rf "$dir"' EXIT
original="$inputs/upstream/Paseo.app/Contents/Resources"
snapshot_inputs() {
  node --input-type=module - "$inputs/upstream" "$inputs/converter" \
    "$runtimes/node" "$runtimes/esbuild" "$runtimes/electron-webkit-host" "$runtimes/pty.node" "$runtimes/spawn-helper" <<'JS'
import fs from 'node:fs'
import { createHash } from 'node:crypto'
async function snapshot(path) {
  const stat = fs.lstatSync(path)
  console.log(stat.mode, JSON.stringify(path))
  if (stat.isDirectory()) {
    for (const name of fs.readdirSync(path).sort()) await snapshot(path+'/'+name)
  } else if (stat.isSymbolicLink()) {
    console.log(JSON.stringify(fs.readlinkSync(path)))
  } else {
    const hash = createHash('sha256')
    for await (const chunk of fs.createReadStream(path)) hash.update(chunk)
    console.log(hash.digest('hex'))
  }
}
for (const path of process.argv.slice(2)) await snapshot(path)
JS
}
snapshot_inputs >"$dir/before"
mkdir -p "$dir/bad/converter/runtime/js" "$dir/bad/converter/src"
cp "$inputs/converter/src/convert.js" "$dir/bad/converter/src/"
for anchor in missing duplicate; do
  file="$dir/bad/converter/runtime/js/bootstrap.js"
  printf '%s\n' 'missing' >"$file"
  if [ "$anchor" = duplicate ]; then
    cat "$inputs/converter/runtime/js/bootstrap.js" "$inputs/converter/runtime/js/bootstrap.js" >"$file"
  fi
  if sh build/convert.sh "$dir/bad" "$runtimes" "$dir/refused.app" >"$dir/log" 2>&1; then exit 1; fi
  grep -q 'patch anchor: .*Module._load' "$dir/log"
  test ! -e "$dir/refused.app"
  test -z "$(find "$dir" -name '.convert-*' -print)"
done
for pass in one two; do
  app="$dir/$pass.app"
  sh build/convert.sh "$inputs" "$runtimes" "$app"
  res="$app/Contents/Resources"
  grep -Fq 'Modified by Mavergreen for Mavericks.' "$app/Contents/Info.plist"
  grep -Fl 'Modified by Mavergreen for Mavericks.' "$res"/app-dist/_expo/static/js/web/*.js >/dev/null
  sh tests/lib/offline.sh "$(command -v node)" tests/desktop/quit.cjs "$res"
  cmp "$app/Contents/MacOS/Paseo" "$runtimes/electron-webkit-host"
  cmp "$res/node" "$runtimes/node"
  cmp "$res/app/node_modules/@esbuild/darwin-x64/bin/esbuild" "$runtimes/esbuild"
  cmp "$res/app/node_modules/esbuild/bin/esbuild" "$runtimes/esbuild"
  for name in pty.node spawn-helper; do
    cmp "$runtimes/$name" "$res/app/node_modules/node-pty/prebuilds/darwin-x64/$name"
  done
  test -x "$res/app/node_modules/node-pty/prebuilds/darwin-x64/spawn-helper"
  test -x "$res/bin/paseo"
  entry="$res/app/node_modules/@getpaseo/cli/bin/paseo"
  head -1 "$entry" | grep -Fq '#!/usr/bin/env '
  sed -n '2p' "$entry" | grep -Fq 'Modified by Mavergreen for Mavericks.'
  cmp packaging/assets.cjs "$res/app/dist/mavericks-assets.cjs"
  cmp packaging/cli-install.cjs "$res/app/dist/integrations/cli-install/index.js"
  grep -Eq 'protocol\.handle\((app_scheme_js_1\.)?APP_SCHEME, require\("\./mavericks-assets\.cjs"\)\((appDistDir|getAppDistDir\(\))\)\)' "$res/app/dist/main.js"
  test ! -e "$res/app/node_modules/sherpa-onnx-darwin-x64/sherpa-onnx.node"
  cmp "$inputs/converter/LICENSE" "$res/LICENSE.Electron-Converter"
  cmp "$original/LICENSES.chromium.html" "$res/LICENSES.chromium.html"
  cmp "$original/LICENSE.electron.txt" "$res/LICENSE.electron.txt"
  diff -qr "$original/builtin-plugins" "$res/builtin-plugins"
  node - "$inputs" "$res" <<'JS'
const assert = require('node:assert/strict')
const fs = require('node:fs')
const [inputs,res] = process.argv.slice(2)
const asar = require(inputs+'/converter/src/asar.js')
const archive = asar.readArchive(inputs+'/upstream/Paseo.app/Contents/Resources/app.asar')
const agent = 'node_modules/@getpaseo/server/dist/server/server/agent/'
const changed = new Set(['node_modules/node-pty/lib/unixTerminal.js',
  agent+'providers/claude/agent.js', agent+'providers/codex-app-server-agent.js',
  agent+'providers/cli-installation.js', agent+'provider-installation/provider-installations.js','dist/main.js', 'dist/features/auto-updater.js',
  'node_modules/@getpaseo/cli/dist/index.js', 'dist/daemon/node-entrypoint-runner.js',
  'node_modules/@getpaseo/server/dist/scripts/supervisor-entrypoint.js',
  'node_modules/@getpaseo/server/dist/server/server/daemon-worker.js',
  'dist/daemon/runtime-paths.js', 'dist/daemon/daemon-manager.js', 'dist/integrations/cli-install/index.js',
  'node_modules/@getpaseo/server/dist/server/server/config.js'])
for (const dependency of ['electron-updater', 'lazy-val', 'sherpa-onnx-node', 'sherpa-onnx-darwin-x64'])
  assert.equal(fs.existsSync(res+'/app/node_modules/'+dependency), false, dependency)
for (const {path} of asar.walk(archive.header)) {
  if (/^node_modules\/(electron-updater|lazy-val|sherpa-onnx-node|sherpa-onnx-darwin-x64)\//.test(path)) continue
  if (!/\.[cm]?js$/.test(path)) continue
  assert.doesNotMatch(fs.readFileSync(res+'/app/'+path,'utf8'), /['"](electron-updater|lazy-val)(?:['"]|\/)/, path)
  if (!path.endsWith('.js')) continue
  const differs = !asar.readFile(archive,path).equals(fs.readFileSync(res+'/app/'+path))
  assert.equal(differs, changed.has(path), path)
  if (differs) assert.equal(fs.readFileSync(res+'/app/'+path,'utf8').split('Modified by Mavergreen for Mavericks.').length, 2, path)
}
asar.close(archive)
const server = res+'/app/node_modules/@getpaseo/server/'
assert.deepEqual(fs.readFileSync(server+'AGENTS.md'),fs.readFileSync(server+'CLAUDE.md'))
assert.equal(JSON.parse(fs.readFileSync(res+'/conversion-manifest.json')).requiredWebKitVersion, null)
JS
  python3 -I - "$original/../Info.plist" "$app/Contents/Info.plist" <<'CHECK'
from pathlib import Path
import plistlib
import sys
source, converted = (plistlib.loads(Path(p).read_bytes()) for p in sys.argv[1:])
source.update(CFBundleName="Mavericks Paseo", CFBundleDisplayName="Mavericks Paseo",
              CFBundleIdentifier="dev.mavergreen.paseo", LSMinimumSystemVersion="10.9")
del source["ElectronAsarIntegrity"]
assert "EHRequiredWebKitVersion" not in converted
assert source == converted
CHECK
done
cmp "$dir/one.app/Contents/Resources/conversion-manifest.json" "$dir/two.app/Contents/Resources/conversion-manifest.json"
snapshot_inputs >"$dir/after"
cmp "$dir/before" "$dir/after"
echo 'PASS two offline conversions with pristine inputs, unchanged plugins and expected JavaScript edits'
