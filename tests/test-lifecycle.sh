#!/bin/sh
# platform: host-agnostic
set -eu
cd "$(dirname "$0")/.."
home=$(mktemp -d "${TMPDIR:-/tmp}/acp.XXXXXX")
trap 'rm -rf "$home"' EXIT
node=$(command -v node)
env -i HOME="$home" PATH="$home" "$node" tests/acp-fixture-test.mjs "$@"
