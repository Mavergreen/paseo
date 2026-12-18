'use strict'
// Run set only between desktop launches in the disposable guest.
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const [res, action, value] = process.argv.slice(2)
assert.ok(['set', 'check'].includes(action) && ['true', 'false'].includes(value),
  'usage: persistence.cjs RESOURCES set|check true|false')
const userDataPath = process.env.PASEO_ELECTRON_USER_DATA_DIR
assert.equal(userDataPath, path.join(process.env.HOME, 'userData'))
const dir = path.join(res, 'app.asar/dist/settings')
const { createDesktopSettingsStore } = require(path.join(dir, 'desktop-settings.js'))
const { createDesktopSettingsCommandHandlers } = require(path.join(dir, 'desktop-settings-commands.js'))

function commands() {
  return createDesktopSettingsCommandHandlers({
    settingsStore: createDesktopSettingsStore({ userDataPath })
  })
}

async function run() {
  const keepRunningAfterQuit = value === 'true'
  if (action === 'set') {
    await commands().patch_desktop_settings({ daemon: { keepRunningAfterQuit } })
  }
  // Check the stored boolean before a fresh store can apply defaults or migrations.
  const file = path.join(userDataPath, 'desktop-settings.json')
  const stored = JSON.parse(fs.readFileSync(file, 'utf8'))
  assert.equal(stored.settings.daemon.keepRunningAfterQuit, keepRunningAfterQuit)
  const { daemon } = await commands().get_desktop_settings()
  assert.equal(daemon.manageBuiltInDaemon, true)
  assert.equal(daemon.keepRunningAfterQuit, keepRunningAfterQuit)
  console.log('PASS desktop settings keepRunningAfterQuit=' + value)
}

run().catch(error => { console.error(error); process.exitCode = 1 })
