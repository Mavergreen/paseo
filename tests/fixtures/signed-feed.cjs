'use strict'
const fs = require('node:fs')
const {execFileSync} = require('node:child_process')
const {generateKeyPairSync, sign} = require('node:crypto')
const {join, basename} = require('node:path')

const [pkg, version, output] = process.argv.slice(2)
if (!fs.existsSync('PUBLISH_HOLD') || !/^\d+\.\d+\.\d+-mavericks\.\d+$/.test(version) ||
    basename(pkg) !== 'paseo-'+version+'.pkg') throw Error('Expected held package fixture')
const bytes = fs.readFileSync(pkg)
if (!bytes.length) throw Error('Empty fixture package')
const {privateKey, publicKey} = generateKeyPairSync('ed25519')
const signature = sign(null, bytes, privateKey).toString('base64')
fs.mkdirSync(output)
function save(name, data) {
  const file = join(output, name)
  fs.writeFileSync(file, data, {flag:'wx'})
  return file
}
function raw(key) {
  return key.export({format:'der', type:'spki'}).subarray(-32).toString('base64')
}
save('key.pub', raw(publicKey))
save('wrong.pub', raw(generateKeyPairSync('ed25519').publicKey))
const notes = save('notes.md', 'Disposable Mavericks qualification.\n')
save('appcast.xml', execFileSync('sh', [
  join(process.env.SHIPYARD_SCRIPTS, 'gen_appcast.sh'), 'Paseo qualification', version,
  'http://127.0.0.1/'+basename(pkg), '10.9.5', notes,
  'sparkle:edSignature="'+signature+'" length="'+bytes.length+'"'
]))
