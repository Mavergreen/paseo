'use strict'
const fs = require('node:fs')
const zlib = require('node:zlib')

function writeCompressed(file, text) {
  const notice = '/* Modified by Mavergreen for Mavericks. */'
  const patched = Buffer.from(text.startsWith(notice) ? text : notice + text)
  fs.writeFileSync(file, patched)
  fs.writeFileSync(file + '.gz', zlib.gzipSync(patched))
  fs.writeFileSync(file + '.br', zlib.brotliCompressSync(patched, {
    params: { [zlib.constants.BROTLI_PARAM_QUALITY]: 5 }
  }))
}

function patchSettingsUi(text, replaceOnce) {
  text = replaceOnce(text, 'p=l.updates.mode,{isDesktopApp:b', 'p="off",{isDesktopApp:b')
  if (text.includes('style:re.aboutUpdateActions,children:[je,we]')) {
    text = replaceOnce(text, 'style:re.aboutUpdateActions,children:[je,we]', 'style:re.aboutUpdateActions,children:[je]')
    return replaceOnce(text, 'children:[be,Se,He]', 'children:[He]')
  }
  // The about section's three rows: keep the updates row, without its install button.
  // Matched by shape, not by its minified names, which change between releases (0.22.3).
  const blocks = text.match(/return b\?\(0,A\.jsxs\)\(A\.Fragment,\{children:\[\(0,A\.jsx\)\(r\(d\[\d+\]\)\.SettingsRow,\{label:e\("settings\.about\.releaseChannel\.label"\)[\s\S]*?\]\}\):null/g) || []
  if (blocks.length !== 1) throw Error('Expected one about-section block, found ' + blocks.length)
  const fullBlock = blocks[0]
  const rowStart = fullBlock.search(/\(0,A\.jsx\)\(r\(d\[\d+\]\)\.View,\{style:r\(d\[\d+\]\)\.settingsStyles\.rowBorder,children:\(0,A\.jsx\)\(r\(d\[\d+\]\)\.SettingsRow,\{label:e\("settings\.about\.updates\.label"\)/)
  if (rowStart === -1) throw Error('Missing about-section updates row')
  const rowEnd = ']})})})'
  const row = fullBlock.slice(rowStart, fullBlock.length - ']}):null'.length)
  if (!row.endsWith(rowEnd)) throw Error('Unexpected end of the about-section updates row')
  const install = row.match(/,\(0,A\.jsx\)\(r\(d\[\d+\]\)\.Button,\{variant:"default",/g) || []
  if (install.length !== 1) throw Error('Expected one install button in the updates row, found ' + install.length)
  const updatesRow = row.slice(0, row.indexOf(install[0])) + rowEnd
  return replaceOnce(text, fullBlock, 'return b?(0,A.jsxs)(A.Fragment,{children:[' + updatesRow + ']}):null')
}

module.exports = function patchRenderer(res, replaceOnce) {
  const web = res + '/app-dist/_expo/static/js/web/'
  const jsFiles = fs.readdirSync(web).filter(name => name.endsWith('.js'))
  const findOne = (needle, label) => {
    const matches = jsFiles.filter(name => fs.readFileSync(web + name, 'utf8').includes(needle))
    if (matches.length !== 1) throw Error('Expected one ' + label)
    return web + matches[0]
  }
  const mainFile = findOne('e.useCliInstall=function', 'renderer CLI hook')
  const settingsFile = findOne('aboutUpdateActions', 'renderer settings bundle')

  const source = fs.readFileSync(mainFile, 'utf8')
  const start = source.indexOf('e.useCliInstall=function')
  const end = source.indexOf('\n', start)
  if (end === -1) throw Error('Missing CLI hook boundary')
  const hook = replaceOnce(source.slice(start, end), '(0,r(d[6]).shouldUseDesktopDaemon)()', 'false')
  let text = fs.readFileSync(__dirname + '/app-region-shim.js', 'utf8') +
    source.slice(0, start) + hook + source.slice(end)
  const hasUpdate = text.match(/return\{hasUpdate:([a-zA-Z_$]),readyToInstall:([a-zA-Z_$]),downloading:/)
  if (!hasUpdate) throw Error('Missing hasUpdate return')
  const hasUpdateFrom = hasUpdate[0]
  const hasUpdateTo = 'return{handoff:' + (hasUpdate[1] === 'l' ? 'u' : 'l') + '.handoff===true,' + hasUpdateFrom.slice('return{'.length)
  for (const [from, to] of [
    ['k=h.releaseChannel,U=h.updates.mode', 'k=h.releaseChannel,U="off"'],
    [hasUpdateFrom, hasUpdateTo],
    ['checkForUpdates:async function(s){if(!s)return null;', 'checkForUpdates:async function(s){if(s?.intent!=="manual")return null;'],
    ['const l="manual"===u?t.now():o.lastCheckedAt;', 'if(s.handoff)return k({...o,status:"idle",availableUpdate:null,errorMessage:null,installMessage:"Look for the Sparkle window. If another check is running, try again shortly."}),s;const l=o.lastCheckedAt;'],
    ['lastCheckedAt:"manual"===u?t.now():o.lastCheckedAt', 'lastCheckedAt:o.lastCheckedAt'],
    ['if("checking"===s)return r(d[0]).i18n.t("desktop.updates.status.checking")',
     'if("idle"===s&&c)return c;if("checking"===s)return r(d[0]).i18n.t("desktop.updates.status.checking")'],
    ['("write_attachment_bytes",{attachmentId:t.attachmentId,bytes:t.bytes,',
     '("write_attachment_base64",{attachmentId:t.attachmentId,base64:(b=>{let s="";for(let i=0;i<b.length;i+=32768)s+=String.fromCharCode.apply(null,b.subarray(i,i+32768));return btoa(s)})(new Uint8Array(t.bytes)),'],
  ]) text = replaceOnce(text, from, to)

  if (settingsFile === mainFile) {
    text = patchSettingsUi(text, replaceOnce)
    writeCompressed(mainFile, text)
  } else {
    writeCompressed(mainFile, text)
    const settingsText = patchSettingsUi(fs.readFileSync(settingsFile, 'utf8'), replaceOnce)
    writeCompressed(settingsFile, settingsText)
  }
}
