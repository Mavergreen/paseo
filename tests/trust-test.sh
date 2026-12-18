#!/bin/sh
# platform: host-agnostic
set -eu
[ "$#" -gt 0 ] || exit 77
node=${1:?pass the packaged Node executable}
d=$(mktemp -d "${TMPDIR:-/tmp}/trust.XXXXXX")
trap 'rm -rf "$d"' EXIT
HOME=$d openssl req -x509 -newkey rsa:2048 -sha256 -nodes -days 1 -subj /CN=localhost \
  -keyout "$d/key" -out "$d/cert" 2>"$d/log"
env -i HOME="$d" PATH=/usr/bin:/bin "$node" --input-type=module - <<'JS'
import assert from 'node:assert/strict'
import tls from 'node:tls'
import { readFileSync } from 'node:fs'
import { once } from 'node:events'
const read = name => readFileSync(process.env.HOME+'/'+name)
const cert = read('cert')
const server = tls.createServer({key:read('key'),cert}, socket => socket.end())
server.listen(0, '127.0.0.1')
await once(server, 'listening')
async function connect(options) {
  const client = tls.connect({port:server.address().port, host:'127.0.0.1', servername:'localhost', ...options})
  try { await once(client, 'secureConnect'); assert(client.authorized) }
  finally { client.destroy() }
}
try {
  await assert.rejects(connect({}), {code:'DEPTH_ZERO_SELF_SIGNED_CERT'})
  await connect({ca:cert})
  await assert.rejects(connect({ca:cert,servername:'invalid.example'}), {code:'ERR_TLS_CERT_ALTNAME_INVALID'})
} finally { server.close() }
console.log('PASS Node default rejection, explicit CA and hostname checks. WebKit UNVERIFIED.')
JS
