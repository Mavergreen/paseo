'use strict'
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const vm = require('node:vm')

function patchCopy(inputs, res) {
  const patch = require('../../packaging/sparkle.cjs')
  const asar = require(path.resolve(inputs, 'converter/src/asar.js'))
  const archive = asar.readArchive(inputs+'/upstream/Paseo.app/Contents/Resources/app.asar')
  const dist = res+'/app/dist/'
  fs.mkdirSync(dist+'features', {recursive:true})
  for (const name of ['main.js', 'features/auto-updater.js'])
    fs.writeFileSync(dist+name, asar.readFile(archive, 'dist/'+name))
  const manager = asar.readFile(archive,'dist/daemon/daemon-manager.js').toString()
  const service = asar.readFile(archive,'dist/features/app-update-service.js').toString()
  asar.close(archive)
  const {replaceOnce} = require('../../packaging/desktop.cjs')
  function edit(file, changes) {
    let text = fs.readFileSync(file,'utf8')
    for (const [from,to] of changes) text = replaceOnce(text,from,to)
    fs.writeFileSync(file,text)
  }
  const main = fs.readFileSync(dist+'main.js')
  patch(res,edit)
  assert.doesNotMatch(fs.readFileSync(dist+'main.js','utf8'), /startAppUpdatePacing/)
  const source = fs.readFileSync(dist+'features/auto-updater.js','utf8')
  fs.writeFileSync(dist+'main.js',main)
  assert.throws(() => patch(res,edit), /Unexpected desktop updater/)
  return {source,manager,service}
}

// Exercise the release's IPC handlers without loading the rest of the daemon.
function commands(manager,api,calls) {
  const parser = manager.match(/function parseAppUpdateCheckIntent\(args\) \{[^}]+\}/)[0]
  const handlers = manager.match(/check_app_update: async [\s\S]+?(?=get_local_daemon_version:)/)[0]
  return vm.runInNewContext(parser+'\n({'+handlers+'})', {
    options:{outputMute:{restoreAll:async () => calls.push('restore audio')}},
    auto_updater_js_1:api,
    loadAutoUpdater:async () => api,
    resolveDesktopAppVersion:() => fs.readFileSync(path.resolve(__dirname,'../../UPSTREAM_VERSION'),'utf8').trim(),
    resolveRequestedReleaseChannel:async () => 'stable',
    stopDesktopDaemon:async reason => calls.push('daemon stop '+reason)
  })
}

// Pin the upstream order separately from our Sparkle check. Supply a ready
// update at the service boundary and record the calls instead of installing.
async function upstreamOrder(manager,service) {
  const calls=[]
  const perform=vm.runInNewContext('('+service.match(/async function performQuitAndInstall\([\s\S]*?\n}/)[0]+')')
  const runtime={quitAndInstall:async options=>{
    calls.push(['install',options.isForceRunAfter])
    return {started:true}
  }}
  const ipc=commands(manager,{
    checkForAppUpdate:async()=>calls.push('check'),
    downloadAndInstallUpdate:async (_,onBeforeQuit)=>
      perform(runtime,{targetVersion:'fixture',onBeforeQuit,restart:true})
  },calls)
  await ipc.check_app_update({intent:'manual'})
  assert.deepEqual(calls,['check'])
  await ipc.install_app_update({})
  assert.deepEqual(calls,['check','restore audio','daemon stop app_update',['install',true]])
  console.log('PASS upstream fixture order',JSON.stringify(calls))
}

async function test({source,manager,service}) {
  if (manager) await upstreamOrder(manager,service)
  const calls = []
  let failure, installed = false
  const api = {}
  vm.runInNewContext(source, {
    exports:api,
    process:{resourcesPath:'/fixture/Resources'},
    require(name) {
      if (name === 'node:fs') return {existsSync(file) {
        assert.equal(file,'/fixture/Resources/.paseo-managed')
        return installed
      }}
      assert.equal(name,'node:child_process')
      return {execFile(file,args,done) {
        calls.push([file,...args])
        done(failure)
      }}
    }
  })
  const ipc = manager ? commands(manager,api,calls) : {
    check_app_update:api.checkForAppUpdate,
    install_app_update:() => api.downloadAndInstallUpdate({}, () => calls.push('daemon stop'))
  }
  const manual = () => ipc.check_app_update({intent:'manual'})
  assert.equal(calls.length,0)
  const standalone = await manual()
  assert.match(standalone.errorMessage,/github[.]com\/Mavergreen\/paseo\/releases/)
  assert.equal(calls.length,0)
  installed = true
  const result = await manual()
  const open = ['/usr/bin/open','/Library/Application Support/Mavergreen/fixture-updater.app','--args','--user']
  assert.deepEqual(calls,[open])
  assert.deepEqual({...result},{handoff:true})
  for (const intent of ['automatic', undefined, 'unknown'])
    assert.deepEqual({...await ipc.check_app_update({intent})},{skipped:true})
  assert.equal(await api.installAppUpdateOnQuit({}),false)
  const install = await ipc.install_app_update({})
  assert.match(install.errorMessage,/Sparkle/)
  assert.deepEqual(calls,[open])
  for (failure of [Object.assign(new Error('missing'),{code:'ENOENT'}), new Error('launch failed')]) {
    const error = await manual()
    assert.deepEqual(Object.keys(error),['errorMessage'])
    assert.match(error.errorMessage,/fixture-updater\.app/)
    assert.match(error.errorMessage,/reinstall/i)
  }
  assert.deepEqual(calls,[open,open,open])
}

const [inputs,res] = process.argv.slice(2)
test(inputs ? patchCopy(inputs,res) : require('../../packaging/sparkle.cjs'))
