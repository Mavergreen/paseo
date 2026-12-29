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
printf '{"name":"@getpaseo/server","version":"0.21.5","license":"Apache-2.0"}\n' > "$resources/app.asar/node_modules/@getpaseo/server/package.json"
for file in notices/node24.txt notices/openssl35.txt notices/libcxx22.txt go126/LICENSE node-pty/LICENSE \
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
printf '{"name":"@anthropic-ai/claude-agent-sdk","version":"0.3.326","license":"SEE LICENSE IN README.md"}\n' > "$resources/app.asar/node_modules/@anthropic-ai/claude-agent-sdk/package.json"
mkdir -p "$resources/app.asar/node_modules/standardwebhooks"
printf '{"name":"standardwebhooks","version":"1.0.0","license":"MIT"}\n' > "$resources/app.asar/node_modules/standardwebhooks/package.json"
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
  if [ "${1:-}" != "" ]; then
    grep -F "$1" "$tmp/log" >/dev/null || { echo "expected '$1', got:" >&2; cat "$tmp/log" >&2; exit 1; }
  fi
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
mkdir -p "$resources/app.asar/node_modules/unlicensed-pkg"
printf '{"name":"unlicensed-pkg","version":"1.0.0","license":"MIT"}\n' > "$resources/app.asar/node_modules/unlicensed-pkg/package.json"
refuse "Missing bundled license file for unlicensed-pkg"
printf '   \n' > "$resources/app.asar/node_modules/unlicensed-pkg/LICENSE"
refuse "Missing bundled license file for unlicensed-pkg"
rm -rf "$resources/app.asar/node_modules/unlicensed-pkg"
mkdir -p "$resources/app.asar/node_modules/copyleft-pkg"
printf '{"name":"copyleft-pkg","version":"1.0.0","license":"GPL-3.0"}\n' > "$resources/app.asar/node_modules/copyleft-pkg/package.json"
printf 'GPL\n' > "$resources/app.asar/node_modules/copyleft-pkg/LICENSE"
refuse "Unreviewed license for copyleft-pkg"
rm -rf "$resources/app.asar/node_modules/copyleft-pkg"
mkdir -p "$resources/app.asar/node_modules/spoof-pkg"
printf '{"name":"standardwebhooks","version":"1.0.0","license":"MIT"}\n' > "$resources/app.asar/node_modules/spoof-pkg/package.json"
refuse "Package name mismatch"
rm -rf "$resources/app.asar/node_modules/spoof-pkg"
mkdir -p "$resources/app.asar/node_modules/@getpaseo/server/node_modules/nested-gpl"
printf '{"name":"nested-gpl","version":"1.0.0","license":"GPL-3.0"}\n' > "$resources/app.asar/node_modules/@getpaseo/server/node_modules/nested-gpl/package.json"
printf 'GPL\n' > "$resources/app.asar/node_modules/@getpaseo/server/node_modules/nested-gpl/LICENSE"
refuse "Unreviewed license for nested-gpl"
rm -rf "$resources/app.asar/node_modules/@getpaseo/server/node_modules"
ln -s "$resources/app.asar/node_modules/standardwebhooks" "$resources/app.asar/node_modules/linked-pkg"
refuse "Unsafe symlink in node_modules"
unlink "$resources/app.asar/node_modules/linked-pkg"
mkdir -p "$resources/builtin-plugins/copyleft-plugin"
printf '{"name":"copyleft-plugin","license":"GPL-3.0"}\n' > "$resources/builtin-plugins/copyleft-plugin/package.json"
refuse "Unreviewed license for builtin plugin copyleft-plugin"
rm -rf "$resources/builtin-plugins/copyleft-plugin"
mkdir -p "$resources/app.asar/node_modules/@anthropic-ai/claude-agent-sdk-darwin-x64"
highlights="$resources/app.asar/node_modules/@pierre/highlights"
mkdir -p "$highlights"
printf '{"name":"@pierre/highlights","license":"apache-2.0"}\n' > "$highlights/package.json"
refuse "Missing or unsafe notice source"
printf '   \n' > "$highlights/NOTICE.md"
refuse "Empty notice:"
printf 'Theme notices\n' > "$highlights/NOTICE.md"
refuse "Missing bundled license file for @pierre/highlights"
printf 'Apache License\n' > "$highlights/LICENSE.md"
mkdir -p "$resources/app.asar/node_modules/@getpaseo/server/licenses"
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
