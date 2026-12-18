import { realpath, stat, open } from 'node:fs/promises'
import { dirname, join, isAbsolute } from 'node:path'

async function prefix(file) {
  const handle = await open(file,'r')
  try {
    const {buffer, bytesRead} = await handle.read(Buffer.alloc(8192),0,8192,0)
    return buffer.toString('utf8',0,bytesRead)
  } finally { await handle.close() }
}

async function locate(runtimeSettings, command) {
  const { createProviderEnv, checkProviderLaunchAvailable } = await import('./provider-launch-config.js')
  const result = await checkProviderLaunchAvailable({
    command, env:createProviderEnv({runtimeSettings})
  }, undefined, {probe:false})
  return result.resolvedPath
}

export async function configuredUpdate(product, binary, runtimeSettings) {
  const config = runtimeSettings?.command
  const replace = config?.mode === 'replace'
  const command = replace ? config.argv[0] : binary
  const args = replace ? config.argv.slice(1) : config?.args
  const executable = await locate(runtimeSettings,command)
  if (!executable && !config) return null
  return managedUpdate(product,{command,executable,args},runtimeSettings)
}

export async function managedUpdate(product, launch, runtimeSettings) {
  if (!launch) return null
  const command = launch.executable ?? launch.command
  const ambiguous = {message:'Check and update this custom command outside Paseo.'}
  if (launch.args?.length || !command || !isAbsolute(command)) return ambiguous
  const link = 'https://github.com/Mavergreen/'+product+'/releases/latest'
  const manual = {link, message:'Update this installation through Mavergreen. See '+link}
  try {
    const file = await realpath(command)
    if (launch.command && launch.command !== command) {
      const candidate = await locate(runtimeSettings,launch.command)
      if (!candidate || await realpath(candidate) !== file) return ambiguous
    }
    if (file.startsWith('/usr/local/mavergreen/')) return manual
    if (!(await stat(file)).isFile()) return ambiguous
    if (product === 'claude-code') {
      const script = await prefix(file)
      if (script.includes('archive=$data/claude-code/current/bin/claude') &&
          script.includes('pkg=/usr/local/mavergreen/bin/claude')) return manual
    }
    const tree = dirname(dirname(file))
    if (await stat(join(tree,'share',product,'requires')).then(s=>s.isFile(), e=>{
      if (e.code !== 'ENOENT') throw e
      return false
    })) return manual
    if (product === 'codex-cli') {
      const manifest = join(tree,'codex-package.json')
      const metadata = await stat(manifest).then(s => s.isFile() ? prefix(manifest) : '{}').catch(e=>{
        if (e.code !== 'ENOENT') throw e
        return '{}'
      })
      if (Object.hasOwn(JSON.parse(metadata),'mavergreenBuild')) return manual
    }
    if (product === 'claude-code' && /\/claude-code\/cache\/[^/]+\/claude$/.test(file)) return manual
    return null
  } catch {
    return {link, message:'Cannot verify the provider installation. Check its launcher before updating.'}
  }
}
