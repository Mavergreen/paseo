'use strict'
const channel = 'https://github.com/Mavergreen/codex-cli/releases/download/codex-builds/latest.json'

module.exports = function patchCodexRelease(agent, edit) {
  const cask = '        return fetchHomebrewCaskVersion(cask, signal);\n'
  edit(agent + '/providers/codex-app-server-agent.js', [
    [cask, cask + `    const tree = executablePath.replace(/\\/bin\\/[^/]+$/, "");
    const fs = await import("node:fs/promises");
    const launcher = await fs.access(tree + "/libexec/codex-cli/install.sh").then(() => true, () => false) ||
        await fs.readFile(tree + "/codex-package.json", "utf8")
            .then((text) => Object.hasOwn(JSON.parse(text), "mavergreenBuild"), () => false);
    if (launcher)
        return fetchReleaseField({ url: ${JSON.stringify(channel)}, field: "mavergreen_codex_version", signal });
`]
  ])
}
