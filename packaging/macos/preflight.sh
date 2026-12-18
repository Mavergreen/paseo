#!/bin/sh
# platform: host-agnostic
set -eu
scripts=${SHIPYARD_SCRIPTS:?}
updater=$(sh "$scripts/product-name.sh" updater-app paseo)
agent=$(sh "$scripts/product-name.sh" agent-label paseo)
case "$updater$agent" in *"'"*) exit 1 ;; esac
printf "_updater='%s'\n_agent='%s'\n" "${updater:?}" "${agent:?}"
cat "$(dirname "$0")/preinstall-hook.sh"
