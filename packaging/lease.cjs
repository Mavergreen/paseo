'use strict'
const fs = require('node:fs')
const path = require('node:path')

// Emitted into the app. Keep this function self-contained.
function acquire(version) {
  const fs = require('node:fs')
  const res = __dirname.slice(0, __dirname.lastIndexOf('/'))
  const marker = res+'/.paseo-managed'
  const gate = '/usr/local/mavergreen/paseo/.launch-ready'
  const expected = version+'\n'
  const options = {bigint:true, throwIfNoEntry:false}
  const managed = fs.lstatSync(marker, options)
  if (!managed) {
    const ssl = fs.lstatSync(res+'/openssl35', options)
    if (ssl?.isDirectory() || (!ssl && fs.lstatSync(res+'/.paseo-build', options)?.isFile())) return
  }

  function valid(stat) {
    return stat?.isFile() && stat.uid === 0n && !(stat.mode & 0o022n) &&
      stat.size === BigInt(expected.length)
  }
  const refused = 'Mavericks Paseo installation is incomplete or changing. Retry after installation.'
  if (process.platform !== 'darwin' || !valid(managed) ||
      fs.readFileSync(marker,'utf8') !== expected) throw Error(refused)

  // tests/desktop/lease.cjs exercises contention with Darwin O_SHLOCK (sys/fcntl.h).
  const O_SHLOCK = 0x10
  const {O_RDONLY, O_NOFOLLOW, O_NONBLOCK} = fs.constants
  let fd
  try {
    fd = fs.openSync(gate, O_RDONLY | O_NOFOLLOW | O_SHLOCK | O_NONBLOCK)
    const locked = fs.fstatSync(fd, options)
    const current = fs.lstatSync(gate, options)
    if (!valid(locked) || !valid(current) || locked.dev !== current.dev ||
        locked.ino !== current.ino || fs.readFileSync(fd,'utf8') !== expected)
      throw Error('Launch lease changed')
    // Retain the descriptor for the process lifetime, including shutdown.
  } catch (cause) {
    if (fd !== undefined) fs.closeSync(fd)
    throw Error(refused, {cause})
  }
}

module.exports = function patch(res, edit, version) {
  if (typeof version !== 'string' || !/^[0-9][0-9A-Za-z.-]*$/.test(version))
    throw Error('Missing or invalid Paseo family version')
  const app = res+'/app'
  // Pin the import itself so an old entry point cannot load a newer guard.
  const lease = app+'/mavericks-lease-'+version+'.cjs'
  fs.writeFileSync(lease, "'use strict';\n("+acquire+")("+JSON.stringify(version)+")\n", {flag:'wx'})
  const server = 'node_modules/@getpaseo/server/dist/'
  for (const [entry, anchor] of [
    ['../runtime/bootstrap.js', "'use strict';\n"],
    ['dist/daemon/node-entrypoint-runner.js', '"use strict";\n'],
    ['dist/main.js', '"use strict";\n'],
    ['node_modules/@getpaseo/cli/bin/paseo', "import '../dist/index.js'"],
    ['node_modules/@getpaseo/cli/dist/index.js', 'import { createRequire as __paseoCliCreateRequire } from "node:module";'],
    [server+'scripts/supervisor-entrypoint.js', 'import { fileURLToPath } from "url";'],
    [server+'server/server/daemon-worker.js', 'import { appendFileSync, mkdirSync } from "node:fs";']
  ]) {
    const file = path.resolve(app,entry)
    const specifier = JSON.stringify(path.relative(path.dirname(file), lease))
    if (!anchor.startsWith('import '))
      edit(file, [[anchor, anchor+'require('+specifier+');\n']])
    else
      edit(file, [[anchor, 'import '+specifier+';\n'+anchor]])
  }
}
