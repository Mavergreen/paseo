import { randomUUID } from 'node:crypto'
import { dirname, join } from 'node:path'
import { setTimeout as sleep } from 'node:timers/promises'

const expected = process.argv[2]
if (!['present', 'absent'].includes(expected)) {
  console.error('usage: desktop-client.mjs present|absent')
  process.exit(1)
}

let types = 'no snapshot'
const timer = setTimeout(() => {
  console.error('Timed out waiting for desktop ' + expected + ', live peers: ' + types)
  process.exit(1)
}, 30000)

async function probe() {
  const res = dirname(process.execPath)
  const { createHostClient } = await import(join(res, 'app.asar/node_modules/@getpaseo/client/dist/node/index.js'))
  const client = createHostClient('unix://' + join(process.env.HOME, 'probe.sock'), {
    clientId: randomUUID(), clientType: 'cli', reconnect: { enabled: false },
    logger: { debug() {}, info() {}, warn() {}, error() {} }
  })
  try {
    await client.connect()
    for (;;) {
      const { sessions } = await client.listConnectedClients()
      const live = sessions.filter(s => s.socketCount > 0)
      if (!live.some(s => s.isCurrentSession && s.clientType === 'cli')) {
        throw new Error('Missing probe session')
      }
      const peers = live.filter(s => !s.isCurrentSession)
      types = peers.map(s => ['browser', 'mobile', 'cli', 'hub', 'mcp'].includes(s.clientType)
        ? s.clientType : 'unknown').join(',') || 'none'
      const desktop = peers.filter(s => s.appKind === 'desktop')
      if (expected === 'present' ? desktop.some(s => s.clientType === 'browser') : !desktop.length) return
      await sleep(500)
    }
  } finally {
    await client.close()
  }
}

try {
  await probe()
  console.log('PASS desktop client ' + expected + ', live peers: ' + types)
} catch {
  console.error('Desktop client probe failed, live peers: ' + types)
  process.exitCode = 1
} finally {
  clearTimeout(timer)
}
