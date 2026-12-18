#!/bin/sh
# platform: host-agnostic
set -eu
[ "$#" -eq 2 ] || { echo 'usage: notices.sh INPUTS RESOURCES_DIR' >&2; exit 2; }
exec python3 -I - "$@" "$(dirname "$0")/licenses" <<'PY'
from pathlib import Path
import sys
import zipfile

inputs, resources, licenses = map(Path, sys.argv[1:])
sources = {
    'Claude-Agent-SDK': resources / 'app.asar/node_modules/@anthropic-ai/claude-agent-sdk/LICENSE.md',
    'Paseo': resources / 'app.asar/node_modules/@getpaseo/server/LICENSE',
    'Electron-Converter': inputs / 'converter/LICENSE',
    'Node': inputs / 'notices/node24.txt',
    'OpenSSL': inputs / 'notices/openssl35.txt',
    'Go': inputs / 'go126/LICENSE',
    'node-pty': inputs / 'node-pty/LICENSE',
    'node-addon-api': inputs / 'node-addon-api/LICENSE.md',
    'esbuild': inputs / 'esbuild/LICENSE.md',
    'xxhash': inputs / 'esbuild/internal/xxhash/LICENSE.txt',
}

for name in ('KaTeX', 'KaTeX-fonts', 'OpenCode', 'xterm.js', 'standardwebhooks', 'msgpackr-extract', 'cookie-signature'):
    sources[name] = licenses / name

def check(path):
    if path.is_symlink() or not path.is_file():
        sys.exit(f"Missing or unsafe notice source: {path}")
    for parent in path.parents:
        if parent in (resources, inputs, licenses):
            return
        if parent.is_symlink():
            sys.exit(f"Unexpected link in notice source: {parent}")
    sys.exit(f"Unexpected notice source: {path}")

if any(p.is_symlink() or not p.is_dir() for p in (resources, inputs, licenses)):
    sys.exit("Expected real input and resource directories")
# Retain these notices at the original locations in the desktop release.
for relative in ('LICENSE.electron.txt', 'LICENSES.chromium.html',
                 'builtin-plugins/openrouter-host-usage-source/LICENSE',
                 'builtin-plugins/worktree-include/LICENSE'):
    path = resources / relative
    check(path)
    if not path.stat().st_size:
        sys.exit(f"Empty notice: {path}")
for source in sources.values():
    check(source)
texts = {name: source.read_bytes() for name, source in sources.items()}
archives = list((inputs / 'goproxy/golang.org/x/sys/@v').glob('*.zip'))
if len(archives) != 1:
    sys.exit("Expected one pinned golang.org/x/sys archive")
archive = archives[0]
check(archive)
with zipfile.ZipFile(archive) as z:
    member = f"golang.org/x/sys@{archive.stem}/LICENSE"
    if z.namelist().count(member) != 1:
        sys.exit(f"Expected one {member}")
    texts['golang-x-sys'] = z.read(member)
for name, data in texts.items():
    if not data.strip():
        sys.exit(f"Empty license for {name}")

dest = resources / 'ThirdPartyNotices'
dest.mkdir()
for name, data in texts.items():
    (dest / ('LICENSE.' + name)).write_bytes(data)
(dest / 'NOTICE.txt').write_text("""Mavergreen adapted Paseo for Mac OS X Mavericks.
This community port changes the desktop host, navigation, daemon and
provider update handling, and terminal integration. It uses a WebKit
host in place of Electron and omits local voice recognition.

The accompanying files reproduce component licenses. Additional
third-party notices appear in the bundled packages under app.asar
and builtin-plugins, and in the license files in Contents/Resources.
LICENSE.OpenCode covers @opencode-ai/sdk and @opencode/{client,protocol,schema}.
LICENSE.xterm.js accompanies @xterm/headless and @xterm/addon-serialize.
LICENSE.KaTeX-fonts accompanies the KaTeX web fonts.
LICENSE.cookie-signature accompanies the server's nested copy.
LICENSE.KaTeX accompanies the web app's KaTeX bundle.
The Claude Agent SDK has separate terms. See LICENSE.Claude-Agent-SDK.
""", encoding='utf-8')
PY
