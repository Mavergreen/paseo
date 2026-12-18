#!/bin/sh
# platform: host-agnostic
set -eu
[ "$#" -gt 0 ] || exit 77
cd "${1:?usage: pty-test.sh INPUTS}"
node <<'JS'
const asar = require('./converter/src/asar');
const assert = require('node:assert/strict');
const archive = asar.readArchive('upstream/Paseo.app/Contents/Resources/app.asar');
for (const name of ['node-pty', 'node-addon-api']) {
  const file = name + '/package.json';
  const bundled = JSON.parse(asar.readFile(archive, 'node_modules/' + file));
  const source = require('./' + file);
  assert.equal(source.name, name);
  assert.equal(source.version, bundled.version);
  console.log(name, source.version);
}
asar.close(archive);
JS
test -s node24/include/node/node_api.h
test -s node-addon-api/napi.h
grep -F 'setsid()' node-pty/src/unix/spawn-helper.cc
if grep -E 'os/availability.h|API_AVAILABLE|POSIX_SPAWN_SETSID' node-pty/src/unix/pty.cc; then
  exit 1
fi
grep -F 'POSIX_SPAWN_SETSIGMASK;' node-pty/src/unix/pty.cc
