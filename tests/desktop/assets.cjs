'use strict'
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const os = require('node:os')
const root = fs.mkdtempSync(path.join(os.tmpdir(),'paseo assets '))
async function test() {
  const handle = require('../../packaging/assets.cjs')(root)
  fs.writeFileSync(root+'/index.html','home')
  fs.writeFileSync(root+'/file with spaces.js','test')
  fs.symlinkSync('../outside.js',root+'/escape.js')
  const index = await handle({url:'paseo://app/workspaces/abc?x=1#hi'})
  assert.equal(index.mimeType,'text/html')
  assert.match(index.headers['Content-Security-Policy'],/frame-src 'none'/)
  assert.match(index.headers['Content-Security-Policy'],/script-src 'self' 'unsafe-eval' paseo:\/\/app/)
  assert.equal(index.path,fs.realpathSync(root+'/index.html'))
  const script = await handle({url:'paseo://app/file%20with%20spaces.js'})
  assert.equal(script.mimeType,'text/javascript')
  assert.equal(script.path,fs.realpathSync(root+'/file with spaces.js'))
  for (const url of [
    'https://app/', 'file:///etc/passwd', 'paseo://app.evil/', 'paseo://evil@app/',
    'paseo://app:90/', 'paseo://app/../index.html', 'paseo://app/%2e%2e/index.html',
    'paseo://app/%252e%252e%252findex.html','paseo://app/%2Fetc%2Fpasswd',
    'paseo://app/..%5cfile','paseo://app/missing.js','paseo://app/escape.js',
    'paseo://app/%00', 'paseo://app/%ff','paseo://app/index.html.gz'
  ]) {
    const result = await handle({url})
    assert.equal(result.statusCode,404,url)
    assert(!result.path && !result.redirect)
  }
  fs.symlinkSync('file with spaces.js',root+'/alias.js')
  assert.equal((await handle({url:'paseo://app/alias.js'})).statusCode,404)
  console.log('PASS local assets, route fallback, origins, traversal and symlinks')
}
test().finally(()=>fs.rmSync(root,{recursive:true}))
