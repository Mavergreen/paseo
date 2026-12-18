#!/bin/sh
# platform: host-agnostic
set -eu
[ "$#" = 3 ] || { echo 'usage: convert.sh INPUTS RUNTIMES OUTPUT_APP' >&2; exit 2; }
root=$(CDPATH= cd "$(dirname "$0")/.." && pwd)
. "$root/build/msc.sh"
rel=$(sh "$SHIPYARD/product-name.sh" updater-app paseo)
export PASEO_UPDATER_APP="/$rel"
exec node "$root/packaging/desktop.cjs" "$@"
