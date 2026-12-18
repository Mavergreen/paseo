#!/bin/sh
# platform: host-agnostic -- runner only, after the stock guest refused the package
set -eu
. tests/fixtures/aquawebkit.version
gh release download "$VERSION" -R Wowfunhappy/WebKit -p Aqua.WebKit.dmg -D deps
echo "$SHA256  deps/Aqua.WebKit.dmg" | shasum -a 256 -c - || exit 1
