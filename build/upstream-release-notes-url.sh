#!/bin/sh
# platform: host-agnostic
set -eu
printf 'https://github.com/getpaseo/paseo/releases/tag/v%s\n' "${1:?expected bare upstream version}"
