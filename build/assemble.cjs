'use strict'
const fs = require('node:fs')
const path = require('node:path')
const { execFileSync } = require('node:child_process')
const [inputs, runtimes, build] = process.argv.slice(2)
const name = 'Mavericks Paseo.app'
const output = path.join(build, name)
const temp = fs.mkdtempSync(path.join(build, '.paseo-'))
const next = path.join(temp, name)
const backup = path.join(temp, 'previous')
try {
  execFileSync('sh', ['build/convert.sh', inputs, runtimes, next], {stdio: 'inherit'})
  const marker = path.join('Contents', 'Resources', '.paseo-build')
  fs.writeFileSync(path.join(next, marker), 'paseo\n')
  const existing = fs.lstatSync(output, { throwIfNoEntry:false })
  if (existing) {
    if (!existing.isDirectory() ||
        !fs.lstatSync(path.join(output, 'Contents')).isDirectory() ||
        !fs.lstatSync(path.join(output, 'Contents', 'Resources')).isDirectory() ||
        !fs.lstatSync(path.join(output, marker)).isFile() ||
        fs.readFileSync(path.join(output, marker), 'utf8') !== 'paseo\n')
      throw Error('Refusing to replace unrelated bundle')
    fs.renameSync(output, backup)
  }
  try { fs.renameSync(next, output) }
  catch (error) {
    if (existing) fs.renameSync(backup, output)
    throw error
  }
  if (existing) fs.rmSync(backup, {recursive:true})
} finally {
  if (!fs.existsSync(backup)) fs.rmSync(temp, {recursive:true, force:true})
}
