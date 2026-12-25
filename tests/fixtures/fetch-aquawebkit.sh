#!/bin/sh
# platform: host-agnostic -- runner only; a VM job runs it after the stock guest refused the package
set -eu
. components/aquawebkit/version
gh release download "$VERSION" -R Wowfunhappy/WebKit -p Aqua.WebKit.dmg -D deps
echo "$SHA256  deps/Aqua.WebKit.dmg" | shasum -a 256 -c - || exit 1
