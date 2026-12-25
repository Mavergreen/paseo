#!/bin/sh
# platform: host-agnostic
# Saves image bytes the way chat previews do: renderer bundle, JSON-only desktop bridge, attachment store.
set -eu
[ -n "${1-}" ] || { echo 'SKIP needs a built app'; exit 77; }
export PASEO_HOME="$(mktemp -d "${TMPDIR:-/tmp}/paseo-attachment.XXXXXXXX")"
trap 'rm -rf "$PASEO_HOME"' EXIT
node - "$1/Contents/Resources" <<'JS'
const fs = require('node:fs'), vm = require('node:vm'), assert = require('node:assert')
const res = process.argv[2]
const web = res + '/app-dist/_expo/static/js/web/'
const modules = fs.readdirSync(web).filter(name => name.endsWith('.js'))
  .flatMap(name => fs.readFileSync(web + name, 'utf8').split('\n'))
  .filter(line => line.startsWith('__d(') && line.includes('e.writeDesktopAttachmentBytes='))
assert.equal(modules.length, 1, 'expected one desktop attachment module')
const store = require(res + '/app/dist/features/attachments.js').createDesktopAttachmentManager()
const commands = {
  write_attachment_bytes: args => store.writeAttachmentBytes(args),
  write_attachment_base64: args => store.writeAttachmentBase64(args),
}
const invokeDesktopCommand = (name, args) => commands[name](JSON.parse(JSON.stringify(args)))
const exported = {}
vm.runInNewContext(modules[0], {
  Uint8Array, btoa, __d: factory => factory(globalThis, () => ({invokeDesktopCommand}), null, null, {}, exported, [0]),
})
;(async () => {
  const bytes = Uint8Array.from({length: 300000}, (_, i) => (i * 31 + (i >> 8)) & 255)
  const view = bytes.subarray(1000, 200000)
  for (const [attachmentId, sent] of [['whole', bytes], ['view', view]]) {
    const {path, byteSize} = await exported.writeDesktopAttachmentBytes({attachmentId, bytes: sent, extension: 'png'})
    assert.equal(byteSize, sent.length)
    assert(fs.readFileSync(path).equals(Buffer.from(sent)))
  }
  console.log('PASS image bytes survive the desktop bridge')
})().catch(error => { console.error(error.message); process.exit(1) })
JS
