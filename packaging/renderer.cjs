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
  const updatesRow = '(0,A.jsx)(r(d[49]).View,{style:r(d[65]).settingsStyles.rowBorder,children:(0,A.jsx)(r(d[43]).SettingsRow,{label:e("settings.about.updates.label"),hint:z,error:y,children:(0,A.jsxs)(r(d[49]).View,{style:de.aboutUpdateActions,children:[(0,A.jsx)(r(d[47]).Button,{variant:"outline",onPress:C,disabled:x||j,children:e(x?"settings.about.updates.checking":"settings.about.updates.check")})]})})})'
  const fullBlock = 'return b?(0,A.jsxs)(A.Fragment,{children:[(0,A.jsx)(r(d[43]).SettingsRow,{label:e("settings.about.releaseChannel.label"),hint:Q(e,H),links:"stable"===H?void 0:D,testID:"settings-release-channel",children:(0,A.jsx)(r(d[64]).SegmentedControl,{value:s.releaseChannel,onValueChange:w,options:_,testID:"settings-release-channel-control"})}),(0,A.jsx)(r(d[49]).View,{style:r(d[65]).settingsStyles.rowBorder,children:(0,A.jsx)(r(d[43]).SettingsRow,{label:e("settings.about.autoUpdate.label"),hint:q(e,p),children:(0,A.jsx)(r(d[64]).SegmentedControl,{value:p,onValueChange:P,options:L,testID:"settings-about-update-mode"})})}),(0,A.jsx)(r(d[49]).View,{style:r(d[65]).settingsStyles.rowBorder,children:(0,A.jsx)(r(d[43]).SettingsRow,{label:e("settings.about.updates.label"),hint:z,error:y,children:(0,A.jsxs)(r(d[49]).View,{style:de.aboutUpdateActions,children:[(0,A.jsx)(r(d[47]).Button,{variant:"outline",onPress:C,disabled:x||j,children:e(x?"settings.about.updates.checking":"settings.about.updates.check")}),(0,A.jsx)(r(d[47]).Button,{variant:"default",onPress:E,disabled:x||j||!B,children:$(e,{isInstalling:j,isDownloading:j&&null!=v,isActionable:B,readyToInstall:R,latestVersion:W})})]})})})]}):null'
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
  const hook = replaceOnce(source.slice(start, end), 'const I=y;let k;', 'const I=false;let k;')
  let text = source.slice(0, start) + hook + source.slice(end)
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
