'use strict'
const assert = require('node:assert/strict')
const fs = require('node:fs')
const vm = require('node:vm')
const zlib = require('node:zlib')
const res = process.argv[2]
const web = res+'/app-dist/_expo/static/js/web/'
const scripts = fs.readdirSync(web).filter(f=>f.endsWith('.js'))
const matches = scripts.filter(f=>fs.readFileSync(web+f,'utf8').includes('e.useCliInstall=function'))
assert.equal(matches.length,1)
const file = web+matches[0]
const source = fs.readFileSync(file,'utf8')
for (const [ext,decode] of [['.gz',zlib.gunzipSync],['.br',zlib.brotliDecompressSync]])
  assert.equal(decode(fs.readFileSync(file+ext)).toString(), source)

function metro(name, deps) {
  const lines = source.split('\n').filter(s=>s.includes('e.'+name+'=function'))
  assert.equal(lines.length,1)
  const result = {}
  vm.runInNewContext(lines[0], {__d(factory,id,ids) {
    factory({}, i=>deps[ids.indexOf(i)], null,null,{},result,ids)
  }}, {timeout:2000})
  return result[name]
}
const translation = {useTranslation:()=>({t:key=>key}),useToast:()=>({})}
const react = {useState:x=>[x,()=>{}],useMemo:f=>f(),useCallback:f=>f}
function statusQuery({enabled}) {
  assert.equal(enabled,false,'CLI status query must stay disabled')
  return {}
}
const hooks = {
  useQueryClient:()=>({}),useQuery:statusQuery,useMutation:()=>({
    mutateAsync:()=>{throw Error('setup tried to install or remove a command')}
  })
}
const useCliInstall = metro('useCliInstall',[
  react,{c:n=>Array(n).fill(Symbol.for('react.memo_cache_sentinel'))},translation,hooks,
  {useDesktopIpcErrorReporter:()=>{},useDesktopIpcQueryErrorToast:()=>{}},translation,
  {shouldUseDesktopDaemon:()=>true},
  {useLocalQuery:statusQuery}
])
const setup = metro('useOrchestrationSetup',[
  react,translation,translation,{useAgentSkills:()=>({connected:false,status:null})},
  {useCliInstall},{useHostFeature:()=>true},{useDaemonConfig:()=>({})},
  {createOnboardingAgentToolsPatch:()=>null}
])
async function run() {
  const page = setup('local')
  assert.equal(page.choices.cli,true)
  assert.equal(await page.apply(),true)
  assert.equal(page.offered.cli,false)
  process.resourcesPath = res
  const cli = require(res+'/app/dist/integrations/cli-install/index.js')
  assert.equal(cli.getBundledCliShimPath(),res+'/bin/paseo')
  fs.accessSync(cli.getBundledCliShimPath(),fs.constants.X_OK)
  assert.equal((await cli.getCliInstallStatus()).installed,true)
  assert.equal((await cli.installCli()).installed,true)
  await assert.rejects(cli.uninstallCli(),/package/)
  await require('./daemon.cjs')(res,cli)
}
run().catch(error=>{console.error(error);process.exitCode=1})
