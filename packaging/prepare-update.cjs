'use strict'

module.exports = function prepareUpdate({status, settings, stop, valid, reply, exit}) {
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
      if (!await valid(ticket)) return
      const latest = await status()
      if (latest.status !== current.status || latest.home !== current.home) return
      if (running) {
        if (!latest.desktopManaged || latest.pid !== current.pid ||
            latest.startedAt !== current.startedAt || latest.version !== current.version ||
            !await managed() || !await valid(ticket)) return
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
