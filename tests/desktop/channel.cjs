'use strict'
const assert = require('node:assert/strict')
const { execFileSync } = require('node:child_process')
const net = require('node:net')

const mode = process.argv[2]

if (mode !== '--peer' && mode !== '--client') {
  const res = process.argv[2]
  if (!res) throw Error('Usage: node tests/desktop/channel.cjs <Resources dir>')
  const launcher = `
import os, socket, subprocess, sys
a, b = socket.socketpair(socket.AF_UNIX, socket.SOCK_STREAM)
a.setblocking(False)
b.setblocking(False)
os.set_inheritable(a.fileno(), True)
os.set_inheritable(b.fileno(), True)
node, script, res = sys.argv[1:4]
p1 = subprocess.Popen([node, script, '--peer', res, str(a.fileno())], pass_fds=(a.fileno(),))
p2 = subprocess.Popen([node, script, '--client', res, str(b.fileno())], pass_fds=(b.fileno(),))
a.close()
b.close()
rc2 = p2.wait()
rc1 = p1.wait()
sys.exit(rc2 or rc1)
`
  execFileSync('python3', ['-I', '-c', launcher, process.execPath, __filename, res], { stdio: 'inherit' })
  process.exit(0)
}

const res = process.argv[3]
const fd = Number(process.argv[4])

if (mode === '--peer') {
  const sock = new net.Socket({ fd, readable: true, writable: true })
  sock.setNoDelay(true)
  let buf = ''
  const pendingCalls = new Map()
  const send = frame => {
    if (!sock.destroyed) sock.write(JSON.stringify(frame) + '\n')
  }
  sock.on('data', chunk => {
    buf += chunk.toString('utf8')
    let idx
    while ((idx = buf.indexOf('\n')) >= 0) {
      const line = buf.slice(0, idx)
      buf = buf.slice(idx + 1)
      if (!line) continue
      const frame = JSON.parse(line)
      if (frame.t === 'res') {
        const cb = pendingCalls.get(frame.id)
        if (cb) {
          pendingCalls.delete(frame.id)
          cb(frame)
        }
        continue
      }
      if (frame.t !== 'cmd') continue
      if (frame.m === 'test.ping') {
        send({ t: 'res', id: frame.id, ok: true, r: frame.p.v })
      } else if (frame.m === 'test.pauseRead') {
        send({ t: 'res', id: frame.id, ok: true, r: 'paused' })
        sock.pause()
        setTimeout(() => sock.resume(), 300)
      } else if (frame.m === 'test.blob') {
        // drained silently
      } else if (frame.m === 'test.slow') {
        setTimeout(() => send({ t: 'res', id: frame.id, ok: true, r: 'slow-ok' }), frame.p.ms)
      } else if (frame.m === 'test.splitUtf8') {
        const payload = Buffer.from(JSON.stringify({ t: 'res', id: frame.id, ok: true, r: 'héllo 🚀' }) + '\n', 'utf8')
        const rocketPos = payload.indexOf(Buffer.from('🚀', 'utf8'))
        assert.ok(rocketPos > 0)
        sock.write(payload.subarray(0, rocketPos + 2))
        setTimeout(() => sock.write(payload.subarray(rocketPos + 2)), 15)
      } else if (frame.m === 'test.reentrant') {
        send({ t: 'evt', n: 'test.deferred', p: { seq: 1 } })
        pendingCalls.set(9001, reply => {
          send({ t: 'res', id: frame.id, ok: true, r: 'outer-ok:' + (reply.ok ? reply.r : 'err') })
        })
        send({ t: 'call', id: 9001, m: 'node.nested', p: {} })
      } else if (frame.m === 'test.inner') {
        send({ t: 'res', id: frame.id, ok: true, r: 'inner-ok' })
      } else if (frame.m === 'test.bye') {
        send({ t: 'res', id: frame.id, ok: true, r: 'bye' })
        sock.end()
      }
    }
  })
  sock.on('error', () => {})
  sock.on('close', () => process.exit(0))
} else {
  const { Channel } = require(res + '/runtime/channel.js')
  async function run() {
    const channel = new Channel(fd)
    const deferredEvents = []
    channel.on('event:test.deferred', p => deferredEvents.push(p))
    channel.handle('node.nested', () => 'got:' + channel.callSync('test.inner', {}, 2000))

    // 1. Idle callSync
    assert.equal(channel.callSync('test.ping', { v: 42 }, 2000), 42)

    // 2. Backpressure bailout and recovery
    assert.equal(channel.callSync('test.pauseRead', {}, 2000), 'paused')
    const big = 'x'.repeat(65536)
    let saturated = false
    for (let i = 0; i < 64; i++) {
      channel.post('test.blob', { i, data: big })
      if (channel.hasPendingWrites()) {
        saturated = true
        break
      }
    }
    assert.equal(saturated, true, 'expected socket write queue to backpressure while peer paused')
    const bailStart = Date.now()
    const bailed = channel.callSync('test.ping', { v: 99 }, 1000)
    const bailElapsed = Date.now() - bailStart
    assert.equal(bailed, null)
    assert.ok(bailElapsed < 200, `expected immediate backpressure bailout, took ${bailElapsed} ms`)

    const drainDeadline = Date.now() + 3000
    while (channel.hasPendingWrites() && Date.now() < drainDeadline) {
      await new Promise(resolve => setTimeout(resolve, 20))
    }
    assert.equal(channel.hasPendingWrites(), false, 'expected write queue to drain after peer resumed')
    assert.equal(channel.callSync('test.ping', { v: 100 }, 2000), 100)

    // 3. Slow peer does not busy-spin CPU
    const cpuBefore = process.cpuUsage()
    const slowRes = channel.callSync('test.slow', { ms: 120 }, 2000)
    const cpuDelta = process.cpuUsage(cpuBefore)
    const cpuMs = (cpuDelta.user + cpuDelta.system) / 1000
    assert.equal(slowRes, 'slow-ok')
    assert.ok(cpuMs < 60, `expected non-spinning wait (<60 ms CPU for 120 ms wait), used ${cpuMs.toFixed(1)} ms`)

    // 4. Multi-byte UTF-8 split across readSync chunks
    assert.equal(channel.callSync('test.splitUtf8', {}, 2000), 'héllo 🚀')

    // 5. Re-entrant callSync via host call + deferred event delivery
    assert.equal(channel.callSync('test.reentrant', {}, 2000), 'outer-ok:got:inner-ok')
    assert.equal(channel.syncDepth, 0)
    assert.equal(channel.syncWaiters.size, 0)
    await new Promise(resolve => setImmediate(resolve))
    assert.deepEqual(deferredEvents, [{ seq: 1 }])

    assert.equal(channel.callSync('test.bye', {}, 2000), 'bye')
    channel.socket.end()
    console.log('PASS channel callSync backpressure bailout, Atomics.wait, UTF-8 split and re-entrancy')
  }
  run().catch(error => {
    console.error(error)
    process.exit(1)
  })
}
