#!/bin/sh
# platform: host-agnostic -- run host fixtures with networking denied
set -eu
case "$(/usr/bin/uname -s)" in
  Darwin) exec /usr/bin/sandbox-exec -p '(version 1)(allow default)(deny network*)' "$@" ;;
  Linux)
    exec /usr/bin/python3 -I -c '
import errno, os, seccomp, sys
policy = seccomp.SyscallFilter(defaction=seccomp.ALLOW)
for operation in ("socket", "connect", "bind", "listen", "accept", "accept4", "io_uring_setup"):
    policy.add_rule(seccomp.ERRNO(errno.EPERM), operation)
policy.load()
os.execv(sys.argv[1], sys.argv[1:])
' "$@" ;;
  *) echo "No network isolation for this host" >&2; exit 1 ;;
esac
