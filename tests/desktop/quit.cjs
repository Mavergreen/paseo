'use strict'
const assert = require('node:assert/strict')
const { EventEmitter } = require('node:events')
const res = process.argv[2]
const { createApp } = require(res+'/runtime/electron/app.js')
const { createQuitLifecycle, stopDesktopManagedDaemonOnQuitIfNeeded } =
  require(res+'/app/dist/daemon/quit-lifecycle.js')

async function exercise(source, keep, owned) {
  const channel = new EventEmitter()
  const actions = []
  channel.post = name => actions.push(name)
  const app = createApp({ channel })
  let release
  const barrier = new Promise(resolve => { release = resolve })
  let done
  const exited = new Promise(resolve => { done = resolve })
  app.exit = code => { actions.push('exit '+code); done() }
  const lifecycle = createQuitLifecycle({
    app, closeTransportSessions() { actions.push('close') },
    async restoreOutputMute() { actions.push('restore audio') },
    stopDesktopManagedDaemonIfNeeded: () => stopDesktopManagedDaemonOnQuitIfNeeded({
      settingsStore: { get: async () => ({daemon:{keepRunningAfterQuit:keep}}) },
      isDesktopManagedDaemonRunning: () => owned,
      showShutdownFeedback() {},
      async stopDaemon() { actions.push('stop'); await barrier }
    }),
    async installAppUpdateOnQuit() { return false },
    createUpdateDeadlineSignal: () => AbortSignal.timeout(1000),
    onStopError: assert.fail, onUpdateError: assert.fail
  })
  app.on('before-quit', lifecycle.handleBeforeQuit)
  if (source === 'native') channel.emit('event:app.beforeQuit')
  else app.quit()
  if (owned && !keep) {
    await new Promise(resolve => setImmediate(resolve))
    app.quit()
    channel.emit('event:app.beforeQuit')
    assert.deepEqual(actions, ['close','restore audio','stop'])
  }
  release()
  const deadline = setTimeout(() => assert.fail('quit stalled'), 2000)
  await exited
  clearTimeout(deadline)
  assert.deepEqual(actions, owned && !keep ? ['close','restore audio','stop','exit 0'] : ['close','restore audio','exit 0'])
}
async function run() {
  for (const source of ['native','app']) {
    await exercise(source,false,true)
    await exercise(source,true,true)
    await exercise(source,false,false)
  }
  const channel = new EventEmitter()
  const calls = []
  channel.post = method => calls.push(method)
  const app = createApp({channel})
  app.once('before-quit', () => { throw Error('fixture failure') })
  assert.throws(() => channel.emit('event:app.beforeQuit'), /fixture failure/)
  app.quit()
  assert.deepEqual(calls, ['app.cancelQuit','app.quit'])
  console.log('PASS native and programmatic quit, duplicate requests, persistence and external ownership')
}
run().catch(error=>{console.error(error);process.exitCode=1})
