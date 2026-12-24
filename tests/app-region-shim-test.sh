#!/bin/sh
# platform: host-agnostic
set -eu
cd "$(dirname "$0")/.."
node - packaging/app-region-shim.js <<'JS'
const assert = require('node:assert/strict')
const fs = require('node:fs')
const vm = require('node:vm')
const shim = fs.readFileSync(process.argv[2], 'utf8')
function engine(native) {
  class CSSStyleDeclaration {
    constructor() { this.props = {} }
    setProperty(name, value) { this.props[name] = value }
    removeProperty(name) { delete this.props[name] }
    getPropertyValue(name) { return this.props[name] || '' }
  }
  if (native) CSSStyleDeclaration.prototype.WebkitAppRegion = ''
  const window = { CSSStyleDeclaration }
  const document = { documentElement: { style: new CSSStyleDeclaration() } }
  vm.runInNewContext(shim, { window, document })
  return CSSStyleDeclaration
}
const Old = engine(false)
const style = new Old()
style.WebkitAppRegion = 'drag'
assert.equal(style.props['-webkit-dashboard-region'], 'dashboard-region(drag rectangle)',
  'React sets style.WebkitAppRegion; WebKit on 10.9 only understands -webkit-dashboard-region')
assert.equal(Object.hasOwn(style, 'WebkitAppRegion'), false, 'the assignment must not become an expando')
style.WebkitAppRegion = 'no-drag'
assert.equal(style.props['-webkit-dashboard-region'], 'dashboard-region(control rectangle)')
style.WebkitAppRegion = ''
assert.equal(style.props['-webkit-dashboard-region'], undefined)
const Native = engine(true)
assert.equal(Object.getOwnPropertyDescriptor(Native.prototype, 'WebkitAppRegion').value, '',
  'an engine or runtime that already handles WebkitAppRegion is left alone')
console.log('PASS app-region shim')
JS
