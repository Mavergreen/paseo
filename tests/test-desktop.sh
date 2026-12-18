#!/bin/sh
# platform: host-agnostic
set -eu
[ "$#" -gt 0 ] || exit 77
offline=$(cd "$(dirname "$0")" && pwd)/lib/offline.sh
[ "$1" = setup ] || exit 2
res=$(cd "${2:?pass converted app}/Contents/Resources" && pwd -P)
home=$(mktemp -d "${TMPDIR:-/tmp}/setup.XXXXXXXX")
trap 'rm -rf "$home"' EXIT
mkdir -p "$home/.local/bin"
for file in .zshrc .bash_profile .profile .bashrc; do echo original > "$home/$file"; done
printf '#!/bin/sh\ntouch "$HOME/unexpected"\nexit 1\n' > "$home/unrelated"
chmod +x "$home/unrelated"
for mode in clean conflict; do
  if [ "$mode" = conflict ]; then cp "$home/unrelated" "$home/.local/bin/paseo"; fi
  env -i HOME="$home" PATH="$home/.local/bin:/usr/bin:/bin" /bin/sh "$offline" "$(command -v node)" \
    "$(dirname "$0")/desktop/setup.cjs" "$res"
  for file in .zshrc .bash_profile .profile .bashrc; do echo original | cmp - "$home/$file"; done
  test ! -e "$home/unexpected"
  if [ "$mode" = conflict ]; then
    cmp "$home/unrelated" "$home/.local/bin/paseo"
  else
    test ! -e "$home/.local/bin/paseo"
    test ! -L "$home/.local/bin/paseo"
  fi
  echo "PASS setup $mode"
done
