'use strict'
const fs = require('node:fs')
const zlib = require('node:zlib')

module.exports = function patchRenderer(res, replaceOnce) {
  const web = res+'/app-dist/_expo/static/js/web/'
  const matches = fs.readdirSync(web).filter(name=>name.endsWith('.js') &&
    fs.readFileSync(web+name,'utf8').includes('e.useCliInstall=function'))
  if (matches.length !== 1) throw Error('Expected one renderer CLI hook')
  const file = web+matches[0]
  const source = fs.readFileSync(file,'utf8')
  const start = source.indexOf('e.useCliInstall=function')
  const end = source.indexOf('\n',start)
  if (end === -1) throw Error('Missing CLI hook boundary')
  const hook = replaceOnce(source.slice(start,end),
    'const I=y;let k;', 'const I=false;let k;')
  let text = source.slice(0,start)+hook+source.slice(end)
  for (const [from,to] of [
    ['k=h.releaseChannel,U=h.updates.mode','k=h.releaseChannel,U="off"'],
    ['p=l.updates.mode,{isDesktopApp:b','p="off",{isDesktopApp:b'],
    ['style:re.aboutUpdateActions,children:[je,we]', 'style:re.aboutUpdateActions,children:[je]'],
    ['children:[be,Se,He]', 'children:[He]'],
    ['return{hasUpdate:l,readyToInstall:p,downloading:', 'return{handoff:u.handoff===true,hasUpdate:l,readyToInstall:p,downloading:'],
    ['checkForUpdates:async function(s){if(!s)return null;', 'checkForUpdates:async function(s){if(s?.intent!=="manual")return null;'],
    ['const l="manual"===u?t.now():o.lastCheckedAt;', `if(s.handoff)return k({...o,status:"idle",availableUpdate:null,errorMessage:null,installMessage:"Look for the Sparkle window. If another check is running, try again shortly."}),s;const l=o.lastCheckedAt;`],
    ['lastCheckedAt:"manual"===u?t.now():o.lastCheckedAt', 'lastCheckedAt:o.lastCheckedAt'],
    ['if("checking"===s)return r(d[0]).i18n.t("desktop.updates.status.checking")',
     'if("idle"===s&&c)return c;if("checking"===s)return r(d[0]).i18n.t("desktop.updates.status.checking")']
  ]) text = replaceOnce(text,from,to)
  const patched = Buffer.from('/* Modified by Mavergreen for Mavericks. */'+text)
  fs.writeFileSync(file,patched)
  fs.writeFileSync(file+'.gz',zlib.gzipSync(patched))
  fs.writeFileSync(file+'.br',zlib.brotliCompressSync(patched,{
    params:{[zlib.constants.BROTLI_PARAM_QUALITY]:5}
  }))
}
