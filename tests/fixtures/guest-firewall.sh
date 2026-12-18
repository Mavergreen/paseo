#!/bin/sh
# platform: macOS-only -- disposable mavericks-vm after Aqua login
set -eu
sh tests/fixtures/check-guest-mode.sh --disposable-aqua-guest "${1:-}" || exit $?
test "$(sw_vers -productVersion)" = 10.9.5
test "$(id -un)" = vagrant
/usr/local/bin/guest-macosx-aqua --check
set -- ${SSH_CONNECTION:?}
test "$#" = 4
test "$4" = 22
case "$1" in *[!0-9.]*|'') exit 1;; esac
rules=$(mktemp /private/tmp/pf.XXXXXXXX)
trap 'rm -f "$rules"' EXIT
cat >"$rules" <<PF
block drop all
pass quick on lo0 all
pass in quick inet proto tcp from $1 to any port 22 flags any no state
pass out quick inet proto tcp from any port 22 to $1 flags any no state
PF
sudo /sbin/pfctl -nf "$rules"
sudo /sbin/pfctl -f "$rules"
if ! sudo /sbin/pfctl -si | grep -q 'Status: Enabled'; then sudo /sbin/pfctl -e; fi
sudo /sbin/pfctl -F states
sudo /sbin/pfctl -si | grep 'Status: Enabled'
sudo /sbin/pfctl -sr | sudo tee /var/root/paseo-pf.rules | grep '^block drop all'
test "$(sudo cat /var/root/paseo-pf.rules | wc -l | tr -d ' ')" = 4
echo 'PASS guest firewall enabled with loopback and VM control SSH exceptions'
