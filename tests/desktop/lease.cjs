'use strict'
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const vm = require('node:vm')
const patch = require('../../packaging/lease.cjs')
const tmp = fs.mkdtempSync(path.join(require('node:os').tmpdir(), 'lease-'))
const version = '1.2.3-mavericks.4'
const file = tmp+'/ready'
const marker = tmp+'/.paseo-managed'
const expected = version+'\n'
const gate = '/usr/local/mavergreen/paseo/.launch-ready'
const shared = 0x10
const exclusive = 0x20
const native = process.platform === 'darwin'
const held = new Set()

try {
  fs.mkdirSync(tmp+'/app')
  const entries = []
  patch(tmp, (name, changes) => {
    const relative = path.relative(tmp+'/app',name)
    entries.push(relative)
    const [[before, after]] = changes
    assert.ok(after.includes(before))
    const link = after.match(/"([^"]*\.cjs)"/)[1]
    assert.equal(path.resolve(path.dirname(name), link), tmp+'/app/mavericks-lease-'+version+'.cjs')
  }, version)
  assert.deepEqual(entries.sort(), [
    '../runtime/bootstrap.js', 'dist/daemon/node-entrypoint-runner.js', 'dist/main.js',
    'node_modules/@getpaseo/cli/bin/paseo', 'node_modules/@getpaseo/cli/dist/index.js',
    'node_modules/@getpaseo/server/dist/scripts/supervisor-entrypoint.js',
    'node_modules/@getpaseo/server/dist/server/server/daemon-worker.js'
  ])
  const script = new vm.Script(fs.readFileSync(tmp+'/app/mavericks-lease-'+version+'.cjs','utf8'))
  function launch({uid=0n, swap=false, busy=false}={}) {
    // Route all reads into this fixture. Never open an installed package's gate.
    function local(name) {
      if (name === gate) return file
      assert.ok(name.startsWith(tmp+'/'))
      return name
    }
    const mock = {
      constants: fs.constants,
      lstatSync(name, options) {
        const stat = fs.lstatSync(local(name), options)
        if (stat) stat.uid = name === gate ? uid : 0n
        return stat
      },
      fstatSync(fd, options) {
        return Object.assign(fs.fstatSync(fd, options), {uid})
      },
      readFileSync(name, options) {
        return fs.readFileSync(typeof name === 'number' ? name : local(name), options)
      },
      openSync(name, flags) {
        assert.equal(name, gate)
        assert.equal(flags, shared | fs.constants.O_NONBLOCK | fs.constants.O_NOFOLLOW)
        if (busy) throw Error('busy')
        const fd = fs.openSync(local(name), native ? flags : flags & ~shared)
        held.add(fd)
        if (swap) {
          fs.renameSync(file, file+'.old')
          fs.writeFileSync(file, expected)
        }
        return fd
      },
      closeSync(fd) {
        held.delete(fd)
        fs.closeSync(fd)
      }
    }
    script.runInNewContext({__dirname:tmp+'/app', process:{platform:'darwin'},
      require(name) { assert.equal(name, 'node:fs'); return mock }})
  }
  assert.throws(() => launch())
  fs.writeFileSync(tmp+'/.paseo-build','paseo\n')
  launch()
  fs.unlinkSync(tmp+'/.paseo-build')
  fs.mkdirSync(tmp+'/openssl35')
  launch()
  assert.equal(held.size, 0)
  fs.rmdirSync(tmp+'/openssl35')
  fs.symlinkSync('/usr/local/mavergreen/openssl35',tmp+'/openssl35')
  assert.throws(() => launch())
  fs.writeFileSync(marker, expected)
  assert.throws(() => launch())
  fs.symlinkSync(marker,file)
  assert.throws(() => launch())
  fs.unlinkSync(file)
  fs.writeFileSync(file, version)
  assert.throws(() => launch())
  fs.writeFileSync(file, expected)
  assert.throws(() => launch({uid:501n}))
  assert.throws(() => launch({swap:true}))
  assert.throws(() => launch({busy:true}))
  fs.chmodSync(file,0o666)
  assert.throws(() => launch())
  fs.chmodSync(file,0o644)
  const other = '1.2.3-mavericks.5\n'
  fs.writeFileSync(file,other)
  assert.throws(() => launch())
  fs.writeFileSync(marker,other)
  assert.throws(() => launch())
  fs.writeFileSync(marker,expected)
  fs.writeFileSync(file,expected)
  assert.equal(held.size,0)
  if (native) {
    const fd = fs.openSync(file,exclusive | fs.constants.O_NONBLOCK)
    try { assert.throws(() => launch()) }
    finally { fs.closeSync(fd) }
  }
  launch()
  launch()
  assert.equal(held.size,2)
  if (native) assert.throws(() => fs.openSync(file,exclusive | fs.constants.O_NONBLOCK), {code:'EAGAIN'})
  console.log('PASS launch leases, generation and inode checks'+(native ? ', Darwin contention' : ''))
} finally {
  for (const fd of held) fs.closeSync(fd)
  fs.rmSync(tmp,{recursive:true,force:true})
}
