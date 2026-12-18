#!/bin/sh
# platform: host-agnostic
set -eu
sh "$(dirname "$0")/lib/offline.sh" "$(command -v node)" - <<'JS'
const assert = require('node:assert/strict')
const server = require('node:net').createServer()
server.once('error', error => {
  assert(['EPERM','EACCES'].includes(error.code), error.message)
  console.log('PASS network denied', error.code)
})
server.listen(0, '127.0.0.1', () => {
  server.close()
  assert.fail('offline fixture could listen')
})
JS
