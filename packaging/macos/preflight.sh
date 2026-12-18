#!/bin/sh
# platform: host-agnostic
set -eu
scripts=${SHIPYARD_SCRIPTS:?}
here=$(dirname "$0")
phase=${1:?}
version=${2:?}
case "$phase" in preflight|preinstall|postinstall) ;; *) exit 1 ;; esac
case "$version" in *[!0-9a-z.-]*) exit 1 ;; esac
. "$scripts/lib/vercmp.sh"
numeric "$(comparison_key "$version")"
updater=$(sh "$scripts/product-name.sh" updater-app paseo)
agent=$(sh "$scripts/product-name.sh" agent-label paseo)
case "$updater$agent" in *"'"*) exit 1 ;; esac
if [ "$phase" = preflight ]; then cat "$here/preinstall-hook.sh"; fi
printf "_updater='%s'\n_agent='%s'\n_phase='%s'\n_version='%s'\n" "${updater:?}" "${agent:?}" "$phase" "$version"
cat <<'HEADER'
PATH=/usr/bin:/bin:/usr/sbin:/sbin
export PATH
/usr/bin/python2.7 -E -s -S - "$ROOT/" "$_phase" "$_version" "$_updater" "$_agent" <<'PASEO_GUARD' || exit 1
comparator = r"""
HEADER
cat "$scripts/lib/vercmp.sh"
cat <<'HEADER'
mavergreen_vercmp "$1" "$2"
"""
HEADER
cat "$here/guard.py"
echo PASEO_GUARD
