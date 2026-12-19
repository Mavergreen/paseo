'use strict'
const fs = require('node:fs')
const path = require('node:path')
const types = new Map(Object.entries({
  '.html':'text/html','.js':'text/javascript','.css':'text/css','.json':'application/json',
  '.woff2':'font/woff2','.png':'image/png','.ico':'image/x-icon','.txt':'text/plain'
}))
const denied = {statusCode:404,mimeType:'text/plain',data:'Not found'}

module.exports = function localAssets(directory) {
  const root = fs.realpathSync(directory)
  return async ({url}) => {
    const match = /^paseo:\/\/app\/([^?#]*)/.exec(url)
    if (!match) return denied
    try {
      const parts = match[1].split('/').map(decodeURIComponent)
      if (parts.some(part=>part==='.' || part==='..' || /[\\/\x00-\x1f%]/.test(part))) return denied
      const ext = path.extname(parts.at(-1))
      const target = path.join(root,...(ext ? parts : ['index.html']))
      const mimeType = types.get(path.extname(target))
      if (!mimeType || (mimeType==='text/html' && target!==path.join(root,'index.html'))) return denied
      if (await fs.promises.realpath(target)!==target || !(await fs.promises.stat(target)).isFile()) return denied
      const headers = {'X-Content-Type-Options':'nosniff'}
      if (mimeType==='text/html')
        headers['Content-Security-Policy']="frame-src 'none'; child-src 'none'; object-src 'none'; base-uri 'none'; script-src 'self' 'unsafe-eval' paseo://app"
      return {path:target,mimeType,headers}
    } catch {
      return denied
    }
  }
}
