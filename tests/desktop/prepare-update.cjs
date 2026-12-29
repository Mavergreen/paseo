'use strict'
const assert = require('node:assert/strict')
const prepare = require('../../packaging/prepare-update.cjs')
async function test(change={}, expected=[], initial={}) {
  const current = {status:'running',desktopManaged:true,pid:123,startedAt:1,home:'/fixture',version:'old',...initial}
  let latest=current, enabled=true, active=true
  const events=[]
  const handler=prepare({
    status:async()=>latest,
    settings:async()=>({daemon:{manageBuiltInDaemon:enabled}}),
    valid:async()=>active, idle:async()=>!change.work,
    dialog:async options=>{
      assert.equal(options.defaultId,0)
      assert.equal(options.cancelId,0)
      if (current.status==='running') assert.match(options.detail,/pending approvals/)
      latest={...current,...change}
      enabled=!change.disabled
      active=!change.expired
      if (change.concurrent) await handler('other')
      return {response:change.cancel?0:1}
    },
    stop:async instance=>{
      assert.equal(instance,current)
      events.push('stop')
      if(change.error) throw Error('failed')
      return {status:change.busy?'running':'stopped'}
    },
    reply:async (ticket,ok)=>{if(ok) events.push(ticket); return !change.lost},
    exit:()=>events.push('exit')
  })
  await handler('allowed')
  assert.deepEqual(events,expected)
}
async function run(){
  const {idle} = require('../../packaging/update-idle.cjs')
  const agent = {status:'idle',pendingPermissions:[]}
  for (const change of [{status:'running'},{activeTurn:{}},{nextTurnPending:true},{status:'initializing'},
    {pendingPermissions:[{}]},{pendingPermissions:undefined},{waitingOn:1},{backgroundWork:{count:1}},{}]) {
    const client = {
      getLastServerInfoMessage:()=>({serverId:'local'}),
      fetchAgents:async ({page,includeBackground})=>{
        assert.equal(includeBackground,true)
        return page.cursor ? {entries:[{agent:{...agent,...change}}],pageInfo:{hasMore:false}} :
          {entries:[{agent}],pageInfo:{hasMore:true,nextCursor:'next'}}
      }
    }
    assert.equal(await idle(client,'local'),Object.keys(change).length===0)
    assert.equal(await idle(client,'another'),false)
  }
  await test({concurrent:true},['stop','allowed','exit'])
  await test({work:true},['stop','allowed','exit'])
  await test({},['allowed','exit'],{status:'stopped'})
  await test({status:'running'},[],{status:'stopped'})
  for(const change of [{pid:1},{startedAt:3},{home:'/other'},{version:'new'},{disabled:true},
    {cancel:true},{expired:true},{desktopManaged:false},{status:'starting'}]) await test(change)
  for(const initial of [{desktopManaged:false},{status:'starting'},{status:'errored'},{pid:0}])
    await test({},[],initial)
  await test({error:true},['stop'])
  await test({busy:true},['stop'])
  await test({lost:true},['stop','allowed'])
  console.log('PASS explicit install consent, ownership, cancellation, stale identity and failed stop')
}
run().catch(error=>{console.error(error); process.exitCode=1})
