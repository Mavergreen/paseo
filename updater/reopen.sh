#!/bin/sh
# platform: macOS-only -- LaunchServices after confirmed Sparkle installation
set -eu
domain='@PASEO_DOMAIN@'
expected=$(/usr/bin/defaults read "$domain" PaseoReopenVersion 2>/dev/null) || exit 0
/usr/bin/defaults delete "$domain" PaseoReopenVersion
[ "$expected" = "$(cat "/Applications/Mavericks Paseo.app/Contents/Resources/.launch-ready")" ] || exit 0
exec /usr/bin/open '/Applications/Mavericks Paseo.app'
