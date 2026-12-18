#!/bin/sh
# platform: host-agnostic
set -eu
MAVERICKS_ROOT=$(cd "$(dirname "$0")/.." && pwd)
export MAVERICKS_ROOT
. "$MAVERICKS_ROOT/build/msc.sh"
export MAVERICKS_UPSTREAM_FILE="$MAVERICKS_ROOT/UPSTREAM_VERSION"
exec sh "$SHIPYARD/version.sh" "$@"
