#!/bin/sh
# platform: host-agnostic
set -eu
[ "$#" -gt 0 ] || exit 77
cd "$(dirname "$0")/.."
app=${1:?pass converted app}
agent="$app/Contents/Resources/app/node_modules/@getpaseo/server/dist/server/server/agent"
home=$(mktemp -d "${TMPDIR:-/tmp}/codex-release.XXXXXX")
trap 'rm -rf "$home"' EXIT
env -i HOME="$home" PATH="$home" "$(command -v node)" --input-type=module - "$agent" <<'JS'
import assert from 'node:assert/strict'
import fs from 'node:fs'
import {pathToFileURL} from 'node:url'
const agent = process.argv[2]
const {CodexAppServerAgentClient} = await import(pathToFileURL(agent+'/providers/codex-app-server-agent.js'))
const home = process.env.HOME
const logger = {child(){return this},warn(){},info(){},debug(){},error(){}}
const fetched = []
globalThis.fetch = async url => {
  fetched.push(String(url))
  const body = String(url).includes('Mavergreen/codex-cli')
    ? {tag_name:'rust-v0.180.0-mavericks.2', mavergreen_codex_version:'0.180.0'}
    : {tag_name:'rust-v0.181.0'}
  return new Response(JSON.stringify(body), {status:200, headers:{'content-type':'application/json'}})
}
async function check(tree, layout) {
  fs.mkdirSync(tree+'/bin', {recursive:true})
  fs.writeFileSync(tree+'/bin/codex', '#!/bin/sh\necho codex-cli 0.179.0\n', {mode:0o755})
  if (layout === 'launcher') {
    fs.mkdirSync(tree+'/libexec/codex-cli', {recursive:true})
    fs.writeFileSync(tree+'/libexec/codex-cli/install.sh', '')
  }
  if (layout === 'release') fs.writeFileSync(tree+'/codex-package.json', JSON.stringify({version:'0.179.0', mavergreenBuild:'0.179.0-mavericks.1'}))
  if (layout === 'upstream-release') fs.writeFileSync(tree+'/codex-package.json', JSON.stringify({version:'0.179.0'}))
  const client = new CodexAppServerAgentClient(logger, {command:{mode:'replace', argv:[tree+'/bin/codex']}})
  fetched.length = 0
  return {result: await client.installation.checkForUpdates({installedVersion:'0.179.0'}), urls:[...fetched]}
}
const channel = ['https://github.com/Mavergreen/codex-cli/releases/download/codex-builds/latest.json']
const upstream = ['https://api.github.com/repos/openai/codex/releases/latest']
for (const [layout, urls, latest] of [['launcher', channel, '0.180.0'], ['release', channel, '0.180.0'],
                                      ['upstream-release', upstream, '0.181.0'], ['plain', upstream, '0.181.0']]) {
  const {result, urls: fetched} = await check(home+'/stage with spaces/'+layout, layout)
  assert.deepEqual(fetched, urls, layout+': a Mavergreen codex-cli, launcher or release directory, is compared with the build its own `codex update` installs; any other install keeps upstream Paseo\'s check')
  assert.deepEqual(result, {status:'available', versions:[latest]}, layout)
}
console.log('PASS codex release channel')
JS
