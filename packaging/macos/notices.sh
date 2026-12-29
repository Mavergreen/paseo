#!/bin/sh
# platform: host-agnostic
set -eu
[ "$#" -eq 2 ] || { echo 'usage: notices.sh INPUTS RESOURCES_DIR' >&2; exit 2; }
exec python3 -I - "$@" "$(dirname "$0")/licenses" <<'PY'
import json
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
    'libcxx22': inputs / 'notices/libcxx22.txt',
    'Go': inputs / 'go126/LICENSE',
    'node-pty': inputs / 'node-pty/LICENSE',
    'node-addon-api': inputs / 'node-addon-api/LICENSE.md',
    'esbuild': inputs / 'esbuild/LICENSE.md',
    'xxhash': inputs / 'esbuild/internal/xxhash/LICENSE.txt',
}

for name in ('KaTeX', 'KaTeX-fonts', 'OpenCode', 'xterm.js', 'standardwebhooks', 'msgpackr-extract', 'cookie-signature'):
    sources[name] = licenses / name

PERMISSIVE_LICENSES = {
    'MIT',
    'ISC',
    'Apache-2.0',
    'BSD-2-Clause',
    'BSD-3-Clause',
    '0BSD',
    'CC0-1.0',
    'BlueOak-1.0.0',
    'Python-2.0',
    'Unlicense',
    'Zlib',
    '(AFL-2.1 OR BSD-3-Clause)',
    '(MIT OR CC0-1.0)',
}

SUPPLEMENTAL_COVERED = {
    '@esbuild/darwin-x64': 'MIT',
    'cookie-signature': 'MIT',
    '@opencode-ai/sdk': 'MIT',
    '@opencode/client': 'MIT',
    '@opencode/protocol': 'MIT',
    '@opencode/schema': 'MIT',
    '@xterm/addon-serialize': 'MIT',
    '@xterm/headless': 'MIT',
    'standardwebhooks': 'MIT',
    '@msgpackr-extract/msgpackr-extract-darwin-x64': 'MIT',
}


def check(path):
    if path.is_symlink() or not path.is_file():
        sys.exit(f"Missing or unsafe notice source: {path}")
    for parent in path.parents:
        if parent in (resources, inputs, licenses):
            return
        if parent.is_symlink():
            sys.exit(f"Unexpected link in notice source: {parent}")
    sys.exit(f"Unexpected notice source: {path}")


def has_license_file(directory):
    found = False
    for entry in sorted(directory.iterdir()):
        if not entry.name.lower().startswith(('license', 'licence', 'copying')):
            continue
        if entry.is_symlink():
            sys.exit(f"Unsafe license symlink: {entry}")
        if entry.is_dir():
            continue
        if not entry.is_file():
            sys.exit(f"Unsafe license entry: {entry}")
        if entry.read_bytes().strip():
            found = True
    return found


def walk_node_modules(nm_dir):
    if nm_dir.is_symlink() or not nm_dir.is_dir():
        sys.exit(f"Unsafe node_modules directory: {nm_dir}")
    for entry in sorted(nm_dir.iterdir()):
        if entry.is_symlink():
            sys.exit(f"Unsafe symlink in node_modules: {entry}")
        if entry.name == '.bin':
            continue
        if entry.name.startswith('.'):
            if entry.is_dir():
                sys.exit(f"Unexpected hidden directory in node_modules: {entry}")
            continue
        if not entry.is_dir():
            continue
        if entry.name.startswith('@'):
            for scoped in sorted(entry.iterdir()):
                if scoped.is_symlink():
                    sys.exit(f"Unsafe symlink in node_modules: {scoped}")
                if not scoped.is_dir():
                    continue
                yield f"{entry.name}/{scoped.name}", scoped
                nested = scoped / 'node_modules'
                if nested.exists() or nested.is_symlink():
                    yield from walk_node_modules(nested)
        else:
            yield entry.name, entry
            nested = entry / 'node_modules'
            if nested.exists() or nested.is_symlink():
                yield from walk_node_modules(nested)


def audit_package_tree(nm_root):
    for expected_name, pkg_dir in walk_node_modules(nm_root):
        if not any(pkg_dir.iterdir()):
            continue
        pkg_json = pkg_dir / 'package.json'
        if pkg_json.is_symlink() or not pkg_json.is_file():
            sys.exit(f"Missing or unsafe package.json: {pkg_json}")
        try:
            meta = json.loads(pkg_json.read_text(encoding='utf-8'))
        except (OSError, ValueError) as exc:
            sys.exit(f"Unreadable package.json {pkg_json}: {exc}")
        if not isinstance(meta, dict):
            sys.exit(f"Invalid package.json object: {pkg_json}")
        name = meta.get('name')
        if name != expected_name:
            sys.exit(f"Package name mismatch at {pkg_dir}: {name!r} != {expected_name!r}")
        lic = meta.get('license')
        if name == '@pierre/highlights':
            notice = pkg_dir / 'NOTICE.md'
            check(notice)
            if not notice.read_bytes().strip():
                sys.exit(f"Empty notice: {notice}")
            if lic == 'apache-2.0':
                lic = 'Apache-2.0'
        if name == '@anthropic-ai/claude-agent-sdk' and lic == 'SEE LICENSE IN README.md':
            pass
        elif not isinstance(lic, str) or lic not in PERMISSIVE_LICENSES:
            sys.exit(f"Unreviewed license for {name}: {lic!r}")
        if not has_license_file(pkg_dir):
            expected_lic = SUPPLEMENTAL_COVERED.get(name)
            if expected_lic is None:
                sys.exit(f"Missing bundled license file for {name} ({meta.get('version', '?')})")
            if lic != expected_lic:
                sys.exit(f"Supplemental license changed for {name}: {lic!r} != {expected_lic!r}")


def audit_bundled_licenses():
    audit_package_tree(resources / 'app.asar/node_modules')

    plugins_dir = resources / 'builtin-plugins'
    if plugins_dir.is_symlink() or not plugins_dir.is_dir():
        sys.exit(f"Missing or unsafe builtin-plugins directory: {plugins_dir}")
    for plugin in sorted(plugins_dir.iterdir()):
        if plugin.is_symlink():
            sys.exit(f"Unsafe symlink in builtin-plugins: {plugin}")
        if not plugin.is_dir():
            continue
        has_license_file(plugin)
        pkg_json = plugin / 'package.json'
        if pkg_json.exists() or pkg_json.is_symlink():
            if pkg_json.is_symlink() or not pkg_json.is_file():
                sys.exit(f"Unsafe plugin package.json: {pkg_json}")
            meta = json.loads(pkg_json.read_text(encoding='utf-8'))
            lic = meta.get('license') if isinstance(meta, dict) else None
            if not isinstance(lic, str) or lic not in PERMISSIVE_LICENSES:
                sys.exit(f"Unreviewed license for builtin plugin {plugin.name}: {lic!r}")
        nested = plugin / 'node_modules'
        if nested.exists() or nested.is_symlink():
            audit_package_tree(nested)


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
audit_bundled_licenses()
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
This community port changes the desktop host, navigation, daemon,
app update handling and terminal integration. It uses a WebKit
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
