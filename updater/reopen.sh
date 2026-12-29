#!/bin/sh
# platform: macOS-only -- LaunchServices after confirmed Sparkle installation
set -eu
domain='@PASEO_DOMAIN@'
ready="$(cat "/Applications/Mavericks Paseo.app/Contents/Resources/.launch-ready")"
if expected=$(/usr/bin/defaults read "$domain" PaseoReopenVersion 2>/dev/null); then
  /usr/bin/defaults delete "$domain" PaseoReopenVersion
  [ "$expected" = "$ready" ] || exit 0
  exec /usr/bin/open '/Applications/Mavericks Paseo.app'
fi
expected=$(/usr/bin/defaults read "$domain" PaseoRestartDaemonVersion 2>/dev/null) || exit 0
home=$(/usr/bin/defaults read "$domain" PaseoRestartDaemonHome 2>/dev/null) || exit 0
/usr/bin/defaults delete "$domain" PaseoRestartDaemonVersion
/usr/bin/defaults delete "$domain" PaseoRestartDaemonHome
[ "$expected" = "$ready" ] || exit 0
exec '/Applications/Mavericks Paseo.app/Contents/Resources/bin/paseo' daemon start --home "$home"
