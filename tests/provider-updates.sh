#!/bin/sh
# platform: host-agnostic
set -eu
[ "$#" -gt 0 ] || exit 77
offline=$(cd "$(dirname "$0")" && pwd)/lib/offline.sh
cd "$(dirname "$0")/.."
app=${1:?pass converted app}
agent="$app/Contents/Resources/app/node_modules/@getpaseo/server/dist/server/server/agent"
home=$(mktemp -d "${TMPDIR:-/tmp}/provider-updates.XXXXXX")
trap 'rm -rf "$home"' EXIT
env -i HOME="$home" PATH="$home" /bin/sh "$offline" \
  "$(command -v node)" --input-type=module - "$agent" <<'JS'
import assert from 'node:assert/strict'
import fs from 'node:fs'
import {pathToFileURL} from 'node:url'
const agent = process.argv[2]
const load = file => import(pathToFileURL(agent+'/'+file))
const {ProviderInstallations} = await load('provider-installation/provider-installations.js')
const {managedUpdate} = await load('mavergreen-update.mjs')
const home = process.env.HOME
const shared=home+'/shared'
fs.writeFileSync(shared,'#!/bin/sh\narchive=$data/claude-code/current/bin/claude\npkg=/usr/local/mavergreen/bin/claude\n')
assert.match((await managedUpdate('claude-code',{command:shared})).message,/Mavergreen/)
for (const [id,product] of [['claude','claude-code'], ['codex','codex-cli'], ['pi','pi']]) {
  const base = home+'/stage with spaces/'+product
  fs.mkdirSync(base+'/bin',{recursive:true})
  fs.mkdirSync(base+'/share/'+product,{recursive:true})
  fs.writeFileSync(base+'/share/'+product+'/requires','fixture')
  fs.writeFileSync(base+'/bin/'+id,'#!/bin/sh\nexit 99\n',{mode:0o755})
  const link=home+'/'+id
  fs.symlinkSync(base+'/bin/'+id,link)
  const runtimeSettings={command:{mode:'replace',argv:[link]}}
  const logger={child(){return this},warn(){},info(){},debug(){},error(){}}
  fs.writeFileSync(base+'/bin/'+id,'#!/bin/sh\necho "$@" >> "$HOME/probes"\necho 1.0.0\n')
  let actual
  if (id==='claude') actual=new (await load('providers/claude/agent.js')).ClaudeAgentClient({logger,runtimeSettings})
  if (id==='codex') actual=new (await load('providers/codex-app-server-agent.js')).CodexAppServerAgentClient(logger,runtimeSettings)
  if (id==='pi') actual=new (await load('providers/pi/agent.js')).PiRpcAgentClient({logger,runtimeSettings})
  const live=new ProviderInstallations({resolveClient:()=>actual,logger})
  const view=await live.inspect(id)
  assert.equal(view.updateUrl,'https://github.com/Mavergreen/'+product+'/releases/latest')
  assert.equal(view.canUpdate,undefined)
  const probes=fs.readFileSync(home+'/probes','utf8')
  await live.inspect(id)
  assert.match((await live.checkForUpdates(id)).message,/Mavergreen/)
  assert.equal(fs.readFileSync(home+'/probes','utf8'),probes)
  const directCheck=await actual.installation.checkForUpdates({installedVersion:'1.0.0',signal:new AbortController().signal})
  assert.match(directCheck.message,/Mavergreen/)
  live.update(id)
  for(let i=0;i<200 && live.getUpdate(id).operation.status==='running';i++)
    await new Promise(r=>setTimeout(r,10))
  assert.match(live.getUpdate(id).operation.message,/Mavergreen/)
  assert(fs.readFileSync(home+'/probes','utf8').trim().split('\n').every(line=>line==='--version'))
  assert.match((await managedUpdate(product,{command:'/usr/bin/env',args:[link]})).message,/outside Paseo/)
  const other=home+'/ordinary'
  fs.mkdirSync(other,{recursive:true})
  const executable=other+'/'+id
  fs.writeFileSync(executable,'ordinary',{mode:0o755})
  const bare={executable,command:id}
  assert.match((await managedUpdate(product,bare,{env:{PATH:home}})).message,/outside Paseo/)
  assert.equal(await managedUpdate(product,bare,{env:{PATH:other}}),null)
  const direct=await actual.installation.update({signal:new AbortController().signal,report:()=>{}})
  assert.equal(direct.status,'failed')
  assert.match(direct.message,/Mavergreen/)
  assert(fs.readFileSync(home+'/probes','utf8').trim().split('\n').every(line=>line==='--version'))
  let checks=0, updates=0
  const installation = {
    installUrl:'https://example.invalid/install', updateUrl:'https://example.invalid/update',
    inspect:async()=>({status:'installed',version:'1.0.0'}),
    checkForUpdates:async()=>{checks++;return {status:'current'}},
    update:async()=>{updates++;return {status:'succeeded'}},
    mavergreenUpdate:()=>managedUpdate(product,{command:link})
  }
  const client={installation}
  const service=new ProviderInstallations({resolveClient:()=>client,logger:console})
  const info=await service.inspect(id)
  assert.equal(info.canUpdate,undefined)
  assert.equal(info.updateUrl,'https://github.com/Mavergreen/'+product+'/releases/latest')
  assert.equal((await service.checkForUpdates(id)).status,'unknown')
  service.update(id)
  const settled=async()=>{for(let i=0;i<100;i++){
    const state=service.getUpdate(id)?.operation
    if(state?.status!=='running')return state
    await new Promise(r=>setTimeout(r,5))
  }throw Error('timeout')}
  assert.equal((await settled()).status,'failed')
  assert.deepEqual([checks,updates],[0,0])
  fs.unlinkSync(link)
  fs.writeFileSync(link,'ordinary command',{mode:0o755})
  assert.equal((await service.inspect(id)).canUpdate,true)
  assert.equal((await service.checkForUpdates(id)).status,'current')
  service.update(id)
  assert.equal((await settled()).status,'succeeded')
  assert.deepEqual([checks,updates],[1,1])
  fs.unlinkSync(link)
  fs.symlinkSync(base+'/bin/'+id,link)
  service.update(id)
  assert.equal((await settled()).status,'failed')
  assert.equal(updates,1)
}
console.log('PASS managed and ordinary provider check/update spies and stale actions')
JS
