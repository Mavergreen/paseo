#!/bin/sh
# platform: host-agnostic
set -eu
here=$(cd "$(dirname "$0")" && pwd)
. "$here/msc.sh"
exec python3 "$here/fetch-inputs.py" "$@"
