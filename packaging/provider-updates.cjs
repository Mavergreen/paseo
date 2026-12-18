'use strict'
const fs = require('node:fs')
module.exports = function patchUpdates(agent, edit) {
  fs.copyFileSync(__dirname+'/mavergreen-update.mjs',agent+'/mavergreen-update.mjs')
  for (const [file,depth,anchor,product,binary,check] of [
    ['claude/agent.js','../../','installUrl: CLAUDE_INSTALL_URL,','claude-code','claude',
      'const latest = await this.lookupLatestRelease({'],
    ['codex-app-server-agent.js','../','installUrl: CODEX_INSTALL_URL,','codex-cli','codex',
      'const lookup = this.deps.lookupLatestRelease ?? lookupLatestCodexRelease;'],
    ['cli-installation.js','../','installUrl: options.installUrl,','pi','pi',
      'return checkForUpdates({ cli, installedVersion, signal });']
  ]) {
    const pi = product === 'pi'
    const codex = product === 'codex-cli'
    const settings = pi ? 'runtimeSettings' : 'this.runtimeSettings'
    const policy = '(await import("'+depth+'mavergreen-update.mjs"))'
    const lookup = policy+'.configuredUpdate("'+product+'","'+binary+'",'+settings+')'
    const guard = pi ? 'options.name === "Pi" ? ' : ''
    const fallback = pi ? ' : undefined' : ''
    const before = 'return runUpdateCommand({'
    function protect(line, variable, status) {
      const when = pi ? 'options.name === "Pi" && ' : ''
      return [line, `const blocked = ${when}await ${policy}.managedUpdate("${product}", ${variable}, ${settings});
                if (blocked) return {status: "${status}", message: blocked.message};
                ${line}`]
    }
    const changes = [
      [anchor, anchor+'\n            mavergreenUpdate: '+guard+'async () => '+lookup+fallback+','],
      protect(check, pi ? 'cli' : 'installed', 'unknown'),
      protect(before, pi ? 'cli' : codex ? 'command' : 'installed', 'failed')
    ]
    if (codex) changes.push(['command: command.command,','command: command.executable,'])
    edit(agent+'/providers/'+file, changes)
  }
  edit(agent+'/provider-installation/provider-installations.js', [
    ['if (installation.update)\n            result.canUpdate = true;',
     `const manual = await installation.mavergreenUpdate?.();
        if (manual) {
            if (manual.link) result.installUrl = result.updateUrl = manual.link;
            else delete result.updateUrl;
        } else if (installation.update) {
            result.canUpdate = true;
        }`],
    ['const checkForUpdates = installation?.checkForUpdates;',
     `const manual = await installation?.mavergreenUpdate?.();
        if (manual) return { status: "unknown", message: manual.message };
        const checkForUpdates = installation?.checkForUpdates;`],
    ['(context) => update.call(installation, context)',
     `async (context) => {
            const manual = await installation.mavergreenUpdate?.();
            if (manual) return { status: "failed", message: manual.message };
            return update.call(installation, context);
        }`]
  ])
}
