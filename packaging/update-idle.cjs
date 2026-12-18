'use strict'

async function idle(client, serverId) {
  if (!serverId || client.getLastServerInfoMessage()?.serverId !== serverId) return false
  const seen = new Set()
  let cursor
  for (;;) {
    const {entries,pageInfo} = await client.fetchAgents({
      includeBackground:true, page:{limit:100, cursor}, timeout:5000
    })
    if (!entries.every(({agent:a}) =>
      ['idle','closed','error'].includes(a.status) && !a.activeTurn && !a.nextTurnPending &&
      !a.waitingOn && !(a.backgroundWork?.runningCount ?? a.backgroundWork?.count) &&
      Array.isArray(a.pendingPermissions) && !a.pendingPermissions.length)) return false
    if (pageInfo.hasMore === false) return true
    cursor = pageInfo.nextCursor
    if (!cursor || seen.has(cursor)) return false
    seen.add(cursor)
  }
}

async function check(current, credential) {
  let client
  try {
    const {createHostClient,parseHostTarget} = await import('@getpaseo/client/node')
    const {isLocalHostTarget} = await import('@getpaseo/protocol/host-target')
    const listen = current.listen
    if (!listen || !current.serverId || !current.desktopManaged) return false
    const target = listen.startsWith('/') ? 'unix://'+listen : listen
    if (!isLocalHostTarget(parseHostTarget(target))) return false
    client = createHostClient(target,{
      clientId:require('node:crypto').randomUUID(), clientType:'cli',
      reconnect:{enabled:false}, localCredential:()=>credential(listen)
    })
    await client.connect()
    return await idle(client,current.serverId)
  } catch {
    return false
  } finally {
    if (client) await client.close()
  }
}
module.exports = {check,idle}
