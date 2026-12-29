'use strict'
const assert = require('node:assert/strict')
const prepare = require('../../packaging/prepare-update.cjs')
async function test(change={}, expected=[], initial={}) {
  const current = {status:'running',desktopManaged:true,pid:123,startedAt:1,home:'/fixture',version:'old',...initial}
  let latest=current, enabled=true, active=true
  const events=[]
  const handler=prepare({
    status:async()=>{
      if (events.length===0 && latest===current && change.concurrent) {
        await handler('other')
      }
      return latest
    },
    settings:async()=>({daemon:{manageBuiltInDaemon:enabled}}),
    valid:async()=>active,
    stop:async instance=>{
      assert.equal(instance,current)
      events.push('stop')
      if(change.error) throw Error('failed')
      return {status:change.busy?'running':'stopped'}
    },
    reply:async (ticket,ok)=>{if(ok) events.push(ticket); return !change.lost},
    exit:()=>events.push('exit')
  })
  const orig = Object.keys(change).some(k => ['pid','startedAt','home','version','disabled','expired','desktopManaged','status'].includes(k))
  if (orig) {
    let calls = 0
    const handler2 = prepare({
      status:async()=>{
        calls++
        if (calls===2) return {...current,...change}
        return current
      },
      settings:async()=>({daemon:{manageBuiltInDaemon:calls<2||!change.disabled}}),
      valid:async()=>calls<2||!change.expired,
      stop:async instance=>{
        assert.equal(instance,current)
        events.push('stop')
        return {status:'stopped'}
      },
      reply:async (ticket,ok)=>{if(ok) events.push(ticket); return !change.lost},
      exit:()=>events.push('exit')
    })
    await handler2('allowed')
    assert.deepEqual(events,expected)
    return
  }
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
  await test({},['allowed','exit'],{status:'stopped'})
  await test({status:'running'},[],{status:'stopped'})
  for(const change of [{pid:1},{startedAt:3},{home:'/other'},{version:'new'},{disabled:true},
    {expired:true},{desktopManaged:false},{status:'starting'}]) await test(change)
  for(const initial of [{desktopManaged:false},{status:'starting'},{status:'errored'},{pid:0}])
    await test({},[],initial)
  await test({error:true},['stop'])
  await test({busy:true},['stop'])
  await test({lost:true},['stop','allowed'])
  console.log('PASS explicit install consent, ownership, cancellation, stale identity and failed stop')
}
run().catch(error=>{console.error(error); process.exitCode=1})
