#!/bin/sh
# platform: host-agnostic
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d "${TMPDIR:-/tmp}/paseo-notices.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
inputs="$tmp/pinned inputs"
resources="$tmp/Example.app/Contents/Resources"
dest="$resources/ThirdPartyNotices"
proxy="$inputs/goproxy/golang.org/x/sys/@v"
mkdir -p "$resources/app.asar/node_modules/@getpaseo/server" "$proxy"
printf 'Paseo\n' > "$resources/app.asar/node_modules/@getpaseo/server/LICENSE"
for file in notices/node24.txt notices/openssl35.txt go126/LICENSE node-pty/LICENSE \
    node-addon-api/LICENSE.md esbuild/LICENSE.md esbuild/internal/xxhash/LICENSE.txt converter/LICENSE; do
  mkdir -p "$inputs/${file%/*}"
  printf '%s\n' "$file" > "$inputs/$file"
done
for file in LICENSE.electron.txt LICENSES.chromium.html \
    builtin-plugins/openrouter-host-usage-source/LICENSE builtin-plugins/worktree-include/LICENSE \
    app.asar/node_modules/@anthropic-ai/claude-agent-sdk/LICENSE.md; do
  mkdir -p "$resources/$(dirname "$file")"
  printf '%s\n' "$file" > "$resources/$file"
done
zip_fixture() {
  python3 -I - "$proxy/v1.zip" "$1" <<'PY'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1], 'w') as archive:
    archive.writestr(sys.argv[2], b"module license\n")
PY
}
collect() {
  sh packaging/macos/notices.sh "$inputs" "$resources"
}
refuse() {
  if collect > "$tmp/log" 2>&1; then echo "unexpected success" >&2; exit 1; fi
  test ! -e "$dest"
}
zip_fixture other/LICENSE
refuse
zip_fixture golang.org/x/sys@v1/LICENSE
mv "$inputs/notices/node24.txt" "$tmp/saved"
refuse
ln -s "$tmp/saved" "$inputs/notices/node24.txt"
refuse
unlink "$inputs/notices/node24.txt"
mv "$tmp/saved" "$inputs/notices/node24.txt"
sdk="$resources/app.asar/node_modules/@anthropic-ai/claude-agent-sdk/LICENSE.md"
mv "$sdk" "$tmp/sdk"
refuse
mv "$tmp/sdk" "$sdk"
mv "$resources/LICENSES.chromium.html" "$tmp/chromium"
refuse
mv "$tmp/chromium" "$resources/LICENSES.chromium.html"
collect
cmp "$sdk" "$dest/LICENSE.Claude-Agent-SDK"
for name in KaTeX KaTeX-fonts OpenCode xterm.js standardwebhooks msgpackr-extract cookie-signature; do
  cmp "packaging/macos/licenses/$name" "$dest/LICENSE.$name"
done
cmp "$dest/LICENSE.Paseo" "$resources/app.asar/node_modules/@getpaseo/server/LICENSE"
cmp "$dest/LICENSE.Node" "$inputs/notices/node24.txt"
cmp "$dest/LICENSE.OpenSSL" "$inputs/notices/openssl35.txt"
cmp "$dest/LICENSE.Go" "$inputs/go126/LICENSE"
cmp "$dest/LICENSE.node-pty" "$inputs/node-pty/LICENSE"
cmp "$dest/LICENSE.node-addon-api" "$inputs/node-addon-api/LICENSE.md"
cmp "$dest/LICENSE.esbuild" "$inputs/esbuild/LICENSE.md"
cmp "$dest/LICENSE.xxhash" "$inputs/esbuild/internal/xxhash/LICENSE.txt"
cmp "$dest/LICENSE.Electron-Converter" "$inputs/converter/LICENSE"
printf 'module license\n' | cmp - "$dest/LICENSE.golang-x-sys"
grep -F 'Mavergreen' "$dest/NOTICE.txt"
if collect > "$tmp/log" 2>&1; then exit 1; fi
cmp "$dest/LICENSE.Node" "$inputs/notices/node24.txt"
echo 'PASS component notices copied verbatim and incomplete collections refused'
