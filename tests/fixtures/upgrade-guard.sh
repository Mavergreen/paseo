#!/bin/sh
# platform: macOS-only -- disposable Mavericks Aqua guest with installed Paseo
set -eu
[ "${1:-}" = --disposable-provisioned-guest ] || exit 77
[ "$#" -ge 7 ] || exit 64
PATH=/usr/bin:/bin:/usr/sbin:/sbin
export PATH
test -f PUBLISH_HOLD
test -f /private/tmp/paseo-stock-passed
test "$(sw_vers -productVersion)" = 10.9.5
test "$(id -un)" = vagrant
test "$(launchctl managername)" = Aqua
sudo -n /sbin/pfctl -si | grep 'Status: Enabled'
sudo -n /sbin/pfctl -sr | sudo -n cmp - /var/root/paseo-pf.rules

same=$2 newer=$3 gui=$4 worker=$5 fixture=$6
shift 6
. tests/fixtures/next-paseo.version
upstream="dist/paseo-$VERSION-mavericks.1.pkg"
test "$gui" != -
test "$worker" != -
test "$gui" != "$worker"
test "$fixture" != "$gui"
test "$fixture" != "$worker"
umask 077
work=$(mktemp -d /private/tmp/paseo-guard.XXXXXXXX)
trap 'rm -rf "$work"' EXIT
app='/Applications/Mavericks Paseo.app'
prefix=/usr/local/mavergreen/paseo
cli=/usr/local/mavergreen/bin/paseo
installed=$(cat "$app/Contents/Resources/.paseo-managed")
test "$installed" = "$(/usr/libexec/PlistBuddy -c 'Print :version' "$prefix/mavergreen.plist")"
test "$(readlink "$prefix/bin/paseo")" = "$app/Contents/Resources/bin/paseo"
test -L "$cli"
test "$cli" -ef "$prefix/bin/paseo"

for pkg in "$same" "$newer" "$upstream"; do
  pkgutil --expand "$pkg" "$work/expanded"
  /usr/bin/python -E -s - "$work/expanded" <<'PY' >>"$work/versions"
import glob, os, sys
from xml.etree import ElementTree
components = [ElementTree.parse(p).getroot()
              for p in glob.glob(os.path.join(sys.argv[1], '*.pkg', 'PackageInfo'))]
version, = [c.attrib['version'] for c in components
            if c.get('identifier') == 'dev.mavergreen.paseo']
print(version)
PY
  rm -rf "$work/expanded"
done
revision=${installed##*-mavericks.}
case $revision in ''|*[!0-9]*) exit 1;; esac
next="${installed%-mavericks.*}-mavericks.$((revision + 1))"
printf '%s\n' "$installed" "$next" "$VERSION-mavericks.1" | cmp - "$work/versions"

snapshot() {
  for pid in "$gui" "$worker" "$fixture"; do
    case "$pid" in -) continue;; ''|0*|*[!0-9]*) exit 1;; esac
    kill -0 "$pid"
    ps -p "$pid" -o pid=,lstart=,comm=
    ps -p "$pid" -o state= | grep -Eq '^[[:space:]]*[RSIU]'
  done
  /usr/bin/python -E -s tests/fixtures/window.py "$gui" >/dev/null
  pkgutil --pkg-info dev.mavergreen.paseo
  for state in "$@"; do
    test -s "$state"
    test -f "$state"
    test ! -L "$state"
  done
  /usr/bin/python -E -s - "$app" "$prefix" "$cli" \
    '/Library/Application Support/Mavergreen/paseo-updater.app' \
    /Library/LaunchAgents/dev.mavergreen.paseo-updatecheck.plist "$@" <<'PY'
import hashlib, os, stat, sys

def record(path):
    info = os.lstat(path)
    mode = info.st_mode
    value = None
    if stat.S_ISLNK(mode):
        value = os.readlink(path)
    elif stat.S_ISREG(mode):
        digest = hashlib.sha256()
        with open(path, 'rb') as source:
            for chunk in iter(lambda: source.read(1024 * 1024), b''):
                digest.update(chunk)
        value = digest.hexdigest()
    elif stat.S_ISDIR(mode):
        for name in sorted(os.listdir(path)):
            record(os.path.join(path, name))
    else:
        sys.exit('Unexpected file type')
    print(repr((path, info.st_ino, mode, info.st_uid, info.st_gid, value)))

for path in sys.argv[1:]:
    record(path)
PY
}

snapshot "$@" >"$work/before"
for pkg in "$same" "$newer" "$upstream"; do
  start=$(sudo -n stat -f %z /var/log/install.log)
  if sudo -n installer -dumplog -pkg "$pkg" -target / >"$work/install" 2>&1; then
    echo "Unexpected replacement by $pkg" >&2
    exit 1
  fi
  sudo -n tail -c "+$((start + 1))" /var/log/install.log >>"$work/install"
  reason='Mavericks Paseo is in use.'
  if [ "$pkg" = "$same" ]; then reason='Mavericks Paseo: requires a newer version'; fi
  grep -F "./preinstall: $reason" "$work/install" >/dev/null
  snapshot "$@" >"$work/after"
  cmp "$work/before" "$work/after"
  echo "PASS refusal of $pkg preserved installation, state and processes $gui $worker $fixture"
done
