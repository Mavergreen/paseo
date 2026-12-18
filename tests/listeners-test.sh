#!/bin/sh
# platform: host-agnostic
set -eu
[ "$#" -gt 0 ] || exit 77
offline=$(cd "$(dirname "$0")" && pwd)/lib/offline.sh
res=$(CDPATH= cd "${1:?pass converted app}/Contents/Resources" && pwd)
home=$(mktemp -d "${TMPDIR:-/tmp}/listeners.XXXXXXXX")
trap 'rm -rf "$home"' EXIT
env -i HOME="$home" PATH=/usr/bin:/bin /bin/sh "$offline" \
  "$(command -v node)" --input-type=module - "$res" <<'JS'
import assert from 'node:assert/strict'
import { pathToFileURL } from 'node:url'
const server = process.argv[2]+'/app/node_modules/@getpaseo/server/dist/server/server/'
const { resolveConfigFromPersisted, resolveReloadableConfig, loadConfig } = await import(pathToFileURL(server+'config.js'))
const { inspectTailscaleNetwork, getMainListenAddress } = await import(pathToFileURL(server+'listeners.js'))
const home = process.env.HOME+'/.paseo'
const fresh = loadConfig(home)
const loopback = '127.0.0.1:6767'
assert.equal(fresh.listen, loopback)
assert.equal(fresh.relayEnabled, false)
assert.equal(fresh.idleRuntimeCleanup, true)
for (const enabled of [undefined, false, true]) {
  const daemon = enabled === undefined ? {} : {relay:{enabled}}
  const config = resolveConfigFromPersisted(home, {daemon})
  assert.equal(config.relayEnabled, enabled ?? false)
  assert.equal(config.relayEnabledMutable, true)
  assert.equal(resolveReloadableConfig({daemon}, config.configReload).relayEnabled, enabled ?? false)
}
for (const listen of [home+'/custom.sock', loopback+',100.64.0.1:6767']) {
  const config = resolveConfigFromPersisted(home, {daemon:{listen}})
  assert.equal(config.listen, listen)
  assert.equal(config.relayEnabled, false)
}
assert.deepEqual(inspectTailscaleNetwork(() => ({en0:[{address:'100.64.0.1'}]})).addresses, [])
assert.equal(getMainListenAddress(loopback+',100.64.0.1:6767'), loopback)
assert.equal(resolveConfigFromPersisted(home, {}, {env:{PASEO_RELAY_ENABLED:'true'}}).relayEnabled, true)
console.log('PASS offline listener and relay configuration')
const loader = server+'speech/providers/local/sherpa/sherpa-onnx-node-loader.js'
const { loadSherpaOnnxNode } = await import(pathToFileURL(loader))
assert.throws(() => loadSherpaOnnxNode(), /Failed to load sherpa-onnx-node/)
console.log('PASS local Sherpa voice unavailable')
JS
