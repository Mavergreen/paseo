'use strict'
const fs = require('node:fs')
const {createHash} = require('node:crypto')

// Replace the whole module so importing it cannot initialize electron-updater.
const app = process.env.PASEO_UPDATER_APP
if (!app || !app.startsWith('/') || !app.endsWith('.app')) throw Error('Missing updater app path')
const source = `/* Modified by Mavergreen for Mavericks. */'use strict'
const {execFile} = require('node:child_process')
const updater = ${JSON.stringify(app)}

exports.checkForAppUpdate = async ({intent}) => {
  if (intent !== 'manual') return {skipped:true}
  if (!process.resourcesPath || !require('node:fs').existsSync(process.resourcesPath+'/.paseo-managed'))
    return {errorMessage:'For standalone updates, visit https://github.com/Mavergreen/paseo/releases/latest.'}
  return new Promise(resolve => {
    execFile('/usr/bin/open', [updater, '--args', '--user'], error => {
      if (error) {
        resolve({errorMessage:'Could not open '+updater+'. Try again or reinstall Mavericks Paseo.'})
      } else {
        resolve({handoff:true})
      }
    })
  })
}

exports.downloadAndInstallUpdate = async () => ({
  installed:false,
  errorMessage:'Use Check for Updates to open Sparkle.'
})
exports.installAppUpdateOnQuit = async () => false
`

const KNOWN_UPDATERS = new Set([
  '30002165704ca2e6fa7a917f9754f822a4c3763a99bfb65881e1eb0d67e8b432',
  '7a14ab4a9c39da63cb0f3d4aa67d2597d5bfc897516010170a4f0fe690e9713c',
])

const PACING_CALLS = [
  'void (0, auto_updater_js_1.startAppUpdatePacing)();',
  `void import("./features/auto-updater.js")
        .then(({ startAppUpdatePacing }) => startAppUpdatePacing())
        .catch((error) => main_1.default.warn("[auto-updater] failed to start update pacing", error));`,
]

module.exports = function patch(res, edit) {
  const dist = res+'/app/dist/'
  const file = dist+'features/auto-updater.js'
  const digest = createHash('sha256').update(fs.readFileSync(file)).digest('hex')
  if (!KNOWN_UPDATERS.has(digest))
    throw Error('Unexpected desktop updater: '+digest)
  const main = fs.readFileSync(dist+'main.js', 'utf8')
  const pacing = PACING_CALLS.find(anchor => main.includes(anchor))
  if (!pacing) throw Error('Missing startAppUpdatePacing call')
  edit(dist+'main.js', [[pacing, '']])
  fs.writeFileSync(file,source)
}
module.exports.source = source
