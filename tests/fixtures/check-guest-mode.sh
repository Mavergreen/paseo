#!/bin/sh
# platform: host-agnostic -- qualification must stay held, publication must not
set -eu
case "${2:-}" in
  --disposable-release-guest) test ! -e PUBLISH_HOLD && test ! -L PUBLISH_HOLD ;;
  "${1:?expected qualification flag}") test -f PUBLISH_HOLD ;;
  *) exit 77 ;;
esac
