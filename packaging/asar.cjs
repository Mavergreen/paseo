'use strict'
const fs = require('node:fs')
const path = require('node:path')

const server = 'node_modules/@getpaseo/server/'
const missing = new Set([
  ...['LICENSE.md', 'claude', 'package.json'].map(name =>
    'node_modules/@anthropic-ai/claude-agent-sdk-darwin-x64/' + name),
  ...['darwin-arm64/spawn-helper', 'darwin-arm64/pty.node',
      'linux-arm64/pty.node', 'linux-x64/pty.node',
      'win32-arm64/conpty.node', 'win32-arm64/conpty_console_list.node',
      'win32-x64/conpty.node', 'win32-x64/conpty_console_list.node']
    .map(name => 'node_modules/node-pty/prebuilds/' + name)
])

// Validate before the analyzer reads any paths. Edit only the in-memory index.
function prepare(archive, length) {
  function visit(files, prefix) {
    for (const [name, item] of Object.entries(files)) {
      if (!name || name === '.' || name === '..' || /[\/\\\0]/.test(name))
        throw Error('Invalid ASAR component: ' + name)
      const file = prefix + name
      if ('link' in item) {
        const target = files['CLAUDE.md']
        if (file !== server+'AGENTS.md' || item.link !== server+'CLAUDE.md' ||
            !target || target.unpacked || 'link' in target || 'files' in target)
          throw Error('Unexpected ASAR link: ' + file)
        files[name] = { ...target }
      } else if ('files' in item) {
        visit(item.files, file + '/')
      } else if (item.unpacked) {
        const stat = fs.lstatSync(archive.archivePath+'.unpacked/'+file, { throwIfNoEntry: false })
        if (stat?.isFile()) continue
        if (stat || !missing.has(file)) throw Error('Unexpected missing or invalid file: ' + file)
        console.log('Absent from release:', file)
        delete files[name]
      } else {
        const offset = Number(item.offset)
        if (!Number.isSafeInteger(offset) || offset < 0 ||
            !Number.isSafeInteger(item.size) || item.size < 0 ||
            archive.baseOffset + offset + item.size > length)
          throw Error('Invalid ASAR extent: ' + file)
      }
    }
  }
  visit(archive.header.files, '')
}

function convert(converter, source, output) {
  const resources = path.join(source, 'Contents/Resources')
  for (const entry of fs.readdirSync(resources, {recursive:true, withFileTypes:true})) {
    if (!entry.isFile() && !entry.isDirectory()) throw Error('Invalid resource: ' + entry.name)
  }
  const asar = require(path.join(converter, 'src/asar.js'))
  const read = asar.readArchive
  asar.readArchive = file => {
    if (path.basename(file) !== 'app.asar') throw Error('Unexpected archive: ' + file)
    const archive = read(file)
    prepare(archive, fs.fstatSync(archive.fd).size)
    const modules = archive.header.files.node_modules.files
    delete modules['electron-updater']
    delete modules['lazy-val']
    delete modules['sherpa-onnx-node']
    delete modules['sherpa-onnx-darwin-x64']
    return archive
  }
  const { readInfoPlist } = require(path.join(converter, 'src/analyze.js'))
  if (readInfoPlist(source).executable !== 'Paseo') throw Error('Unexpected executable')
  require(path.join(converter, 'src/convert.js')).convert(source, output)
}

module.exports = { prepare, convert }
