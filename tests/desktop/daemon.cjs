'use strict'
const assert = require('node:assert/strict')
const fs = require('node:fs')
const vm = require('node:vm')
const {createRequire} = require('node:module')

module.exports = async (res, cli) => {
  const dir=res+'/app/dist/daemon/'
  const filename=dir+'runtime-paths.js'
  const load=createRequire(filename)
  const runtime={}
  const env={...process.env,PASEO_CLI:'unrelated'}
  const processStub={platform:'darwin',execPath:res+'/node',resourcesPath:res,env}
  vm.runInNewContext(fs.readFileSync(filename,'utf8'),{
    exports:runtime,__filename:filename,process:processStub,
    require:name=>name==='electron'?{app:{isPackaged:true}}:load(name)
  })
  const manager=fs.readFileSync(dir+'daemon-manager.js','utf8')
  const start=manager.slice(manager.indexOf('function normalizeVersion('),manager.indexOf('async function stopDesktopDaemon('))
  let current, decision=0, afterDialog=()=>{}, managed=true
  const stops=[], dialogs=[]
  const launches=[]
  const daemonControl={
    readDaemonInstance:async()=>current,
    isSameDaemonInstance:(a,b)=>Boolean(a&&b&&a.pid===b.pid&&a.startedAt===b.startedAt),
    startDaemonInstance:async options=>launches.push(options)
  }
  const context={
    readDesktopManagedLocalCredential:()=>null,
    require:name=>{
      if (name==="./update-idle.cjs") return {check:async()=>true}
      assert.equal(name,"./prepare-update.cjs")
      return ()=>()=>{}
    },
    process:processStub,runtime_paths_js_1:runtime,index_js_1:cli,
    desktop_settings_electron_js_1:{getDesktopSettingsStore:()=>({get:async()=>({daemon:{manageBuiltInDaemon:managed}})})},
    resolveDesktopDaemonStatus:async()=>current,resolveDesktopAppVersion:()=> '1.0.0',
    logDesktopDaemonLifecycle:()=>{},getPaseoHome:()=>process.env.HOME+'/.paseo',
    electron_1:{app:{on(){}},dialog:{showMessageBox:async options=>{
      dialogs.push(options)
      afterDialog()
      return {response:decision}
    }}},
    ownedLaunch:null,stopCapturedDaemon:async options=>stops.push(options),
    daemon_control_1:daemonControl,
    daemon_files_1:daemonControl,
    loadDaemonControl:async()=>daemonControl
  }
  const lifecycle=manager.slice(manager.indexOf('async function stopDesktopDaemon('),manager.indexOf('async function stopCapturedDaemon('))
  const keep=manager.match(/function keepsTerminalsOnStop\([\s\S]*?\n}/)[0]
  const run=vm.runInNewContext(lifecycle+'\n'+keep+'\n'+start+'\nstartDaemon',context)
  for (const status of ['running','starting']) for (const desktopManaged of [true,false]) {
    current={status,desktopManaged,version:'0.9.0',pid:42,startedAt:'then',home:context.getPaseoHome()}
    assert.equal(await run(),current)
    assert.equal(launches.length,0)
  }
  assert.equal(stops.length,0)
  assert.equal(dialogs.length,1)
  assert.equal(dialogs[0].defaultId,0)
  assert.equal(dialogs[0].cancelId,0)
  assert.match(dialogs[0].detail,/pending approvals/)
  const running={...current,status:'running',desktopManaged:true}
  current=running
  await Promise.all([run(),run()])
  assert.equal(dialogs.length,2)
  decision=1
  for (const changed of [{pid:43},{startedAt:'later'},{desktopManaged:false},{version:'1.0.0'},{status:'starting'}]) {
    current=running
    afterDialog=()=>{current={...running,...changed}}
    await run()
    assert.equal(stops.length,0)
    assert.equal(launches.length,0)
  }
  current=running
  afterDialog=()=>{managed=false}
  await run()
  assert.equal(stops.length,0)
  assert.equal(launches.length,0)
  managed=true
  afterDialog=()=>{}
  context.daemon_control_1.readDaemonInstance=async()=>({...running,pid:43})
  await assert.rejects(run(),/changed before restart/)
  assert.equal(launches.length,0)
  assert.equal(stops.length,0)
  context.daemon_control_1.readDaemonInstance=async()=>current
  context.stopCapturedDaemon=async()=>{current={status:'stopped'};managed=false}
  await assert.rejects(run(),/management is disabled/)
  assert.equal(launches.length,0)
  managed=true
  current=running
  context.stopCapturedDaemon=async()=>{current={...running,pid:99,desktopManaged:false}}
  assert.equal((await run()).pid,99)
  assert.equal(launches.length,0)
  current=running
  context.stopCapturedDaemon=async options=>{stops.push(options);current={status:'stopped'}}
  await run()
  assert.equal(stops.length,1)
  assert.equal(stops[0].instance,running)
  assert.equal(stops[0].reason,'version_mismatch')
  assert.equal(stops[0].keepTerminals,true)
  assert.equal(launches.length,1)
  launches.length=0
  current={status:'stopped'}
  await run()
  assert.equal(launches.length,1)
  const launch=launches[0]
  assert.equal(launch.command,res+'/node')
  assert.equal(launch.env.PASEO_CLI,res+'/bin/paseo')
  assert.equal(launch.args[1],res+'/app.asar/dist/daemon/node-entrypoint-runner.js')
  assert.equal(launch.args[3],res+'/app.asar/node_modules/@getpaseo/server/dist/scripts/supervisor-entrypoint.js')

  const events=[]
  const channel=new (require('node:events').EventEmitter)()
  const app=require(res+'/runtime/electron/app.js').createApp({channel})
  let active=true, complete
  channel.call = async (method,payload)=>{
    assert.equal(payload.ticket,'fixture')
    if(method==='app.updateValid') return true
    assert.equal(method,'app.updateReply')
    events.push(payload.allow?'approved':'deferred')
    if(!payload.allow) complete()
    return payload.allow
  }
  app.exit=code=>{assert.equal(code,0);events.push('exit');complete()}
  const stopForUpdate=async options=>{
    assert.equal(options.instance,running)
    assert.equal(options.reason,'app_update')
    assert.equal(options.keepTerminals,true)
    events.push('stop')
    current={status:'stopped'}
  }
  const fixture={
    ...context, electron_1:{app,dialog:context.electron_1.dialog},
    require:name=>name==='./update-idle.cjs'?{check:async()=>!active}:load(name),
    stopCapturedDaemon:stopForUpdate
  }
  vm.runInNewContext(lifecycle+'\n'+keep+'\n'+start,fixture)
  current=running
  async function request(){
    const done = new Promise(resolve=>{complete=resolve})
    const limit=setTimeout(()=>assert.fail('update handoff timed out'),2000)
    channel.emit('event:app.prepareUpdate',{ticket:'fixture'})
    await done
    clearTimeout(limit)
    await new Promise(resolve=>setImmediate(resolve))
  }
  await request()
  assert.deepEqual(events,['deferred'])
  active=false
  await request()
  assert.deepEqual(events,['deferred','stop','approved','exit'])

  const reasons=manager.match(/const DESKTOP_DAEMON_STOP_REASON_VALUES[\s\S]*?function parseDesktopDaemonStopReason[\s\S]*?\n}/)[0]
  const stop=manager.match(/async function stopDesktopDaemon\([\s\S]*?\n}/)[0]
  const handler=manager.slice(manager.indexOf('stop_desktop_daemon:'),manager.indexOf('restart_desktop_daemon:'))
  const replacement=manager.match(/function isReplacement\([\s\S]*?\n}/)[0]
  const invoke=vm.runInNewContext(replacement+'\n'+reasons+'\n'+stop+'\n({'+handler+'}).stop_desktop_daemon',{
    getPaseoHome:()=>{throw Error('reached daemon controls')}
  })
  for (const reason of ['version_mismatch','app_update'])
    await assert.rejects(invoke({reason}),/Updates cannot stop/)
  await assert.rejects(invoke({reason:'manual_ipc'}),/reached daemon controls/)
}
