'use strict'

module.exports = function prepareUpdate({status, idle, settings, stop, dialog, valid, reply, exit}) {
  let pending = false
  return async function prepare(ticket) {
    if (pending) return reply(ticket,false)
    pending = true
    let approved = false
    try {
      const current = await status()
      const managed = async () => (await settings()).daemon.manageBuiltInDaemon
      const running = current.status === 'running'
      if (running ? !current.desktopManaged || !Number.isSafeInteger(current.pid) ||
          current.pid <= 0 || !current.startedAt || !await managed() : current.status !== 'stopped') return
      const answer = await dialog({
        type:'warning', buttons:['Keep Running','Quit and Update'], defaultId:0, cancelId:0,
        message:'Quit Mavericks Paseo to install the update?',
        detail:running ?
          'This stops the built-in daemon even if you normally keep it running. Active work and pending approvals can be interrupted. Older daemons may close terminals. Finish work first.' :
          'Paseo will reopen after the update succeeds.'
      })
      if (answer?.response !== 1 || !await valid(ticket)) return
      const latest = await status()
      if (latest.status !== current.status || latest.home !== current.home) return
      if (running) {
        if (!latest.desktopManaged || latest.pid !== current.pid ||
            latest.startedAt !== current.startedAt || latest.version !== current.version ||
            !await managed() || !await idle(latest) || !await valid(ticket)) return
        const result = await stop(current)
        if (result.status !== 'stopped') return
      }
      approved = await valid(ticket)
    } catch {
      approved = false
    } finally {
      try {
        if (await reply(ticket, approved) && approved) exit()
      } catch {
        // Lost updater connection. Stay open.
      } finally {
        pending = false
      }
    }
  }
}
