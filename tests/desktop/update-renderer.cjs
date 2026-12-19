'use strict'
const assert = require('node:assert/strict')
const fs = require('node:fs')
const vm = require('node:vm')
const web = process.argv[2]+'/Contents/Resources/app-dist/_expo/static/js/web/'
const source = fs.readdirSync(web).filter(f=>f.endsWith('.js'))
  .map(f=>fs.readFileSync(web+f,'utf8')).find(s=>s.includes('e.createDesktopAppUpdater='))
function load(name,deps) {
  const lines=source.split('\n').filter(s=>s.includes('e.'+name+'='))
  assert.equal(lines.length,1)
  const result={}
  vm.runInNewContext(lines[0],{__d(factory,id,ids) {
    factory({},i=>deps[ids.indexOf(i)],null,null,{},result,ids)
  }},{timeout:2000})
  return result
}
async function run() {
  const calls=[]
  let response={handoff:true}
  const cmd = {invokeDesktopCommand:async (name,args)=>{
    calls.push([name,args.intent])
    return response
  }}
  const port=load('checkDesktopAppUpdate',[{},{},cmd,cmd])
  const updater=load('createDesktopAppUpdater',[{i18n:{t:key=>key}}])
  const store=updater.createDesktopAppUpdater({port,now:()=>42})
  await store.checkForUpdates({intent:'automatic',silent:true})
  assert.deepEqual(calls,[])
  await store.checkForUpdates({intent:'manual'})
  assert.deepEqual(calls,[['check_app_update','manual']])
  const state=store.getSnapshot()
  assert.equal(state.status,'idle')
  assert.match(updater.formatStatusText(state),/Sparkle/)
  assert.equal(state.lastCheckedAt,null)
  assert.equal(state.availableUpdate,null)
  response={errorMessage:'missing updater'}
  await store.checkForUpdates({intent:'manual'})
  assert.equal(store.getSnapshot().status,'error')
  assert.equal(store.getSnapshot().errorMessage,response.errorMessage)
  assert.equal(store.getSnapshot().lastCheckedAt,null)
  const allJs = fs.readdirSync(web).filter(f=>f.endsWith('.js'))
    .map(f=>fs.readFileSync(web+f,'utf8')).join('\n')
  if (allJs.includes('children:[He]')) {
    assert(!allJs.includes('children:[be,Se,He]'))
    assert(!allJs.includes('style:re.aboutUpdateActions,children:[je,we]'))
  } else {
    assert(!allJs.includes('settings-release-channel-control'))
    assert(!allJs.includes('settings-about-update-mode'))
    assert(!allJs.includes('isDownloading:j&&null!=v'))
  }
  console.log('PASS manual handoff, launch failure, no automatic check or false update result')
}
run().catch(error=>{console.error(error);process.exitCode=1})
