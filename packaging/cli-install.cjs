/* Modified by Mavergreen for Mavericks. */'use strict'
const fs = require('node:fs')
const path = require('node:path')

function getBundledCliShimPath() {
  if (!path.isAbsolute(process.resourcesPath)) throw Error('Missing Paseo resources')
  return path.join(process.resourcesPath,'bin','paseo')
}

async function getCliInstallStatus() {
  const shim = getBundledCliShimPath()
  try {
    await fs.promises.access(shim,fs.constants.X_OK)
    return {installed:(await fs.promises.lstat(shim)).isFile()}
  } catch {
    return {installed:false}
  }
}

async function installCli() {
  const status = await getCliInstallStatus()
  if (!status.installed) throw Error('The bundled CLI is missing. Reinstall the Mavericks Paseo package.')
  return status
}

async function uninstallCli() {
  throw Error('Remove the Mavericks Paseo package to uninstall its CLI.')
}

module.exports = { getBundledCliShimPath, getCliInstallStatus, installCli, uninstallCli }
