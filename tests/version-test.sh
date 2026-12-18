#!/bin/sh
# platform: host-agnostic
set -eu
cd "$(dirname "$0")/.."
root=$PWD
tmp=$(mktemp -d "${TMPDIR:-/tmp}/paseo-version.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
unset MAVERICKS_ROOT MAVERICKS_TAGS MAVERICKS_UPSTREAM_FILE GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
export HOME="$tmp"
mkdir "$tmp/build"
cp build/version.sh build/lib.sh build/msc.sh build/upstream-release-notes-url.sh "$tmp/build/"
cp UPSTREAM_VERSION "$tmp/"
cd "$tmp"
# platform: Some mounted test trees report a different owner. Trust only this private fixture.
git config --file "$HOME/.gitconfig" safe.directory "$(pwd -P)"
git init -q
git -c user.name=Test -c user.email=test@example.invalid commit -qm fixture --allow-empty
. "$PWD/build/lib.sh"
upstream=$(upstream_version)
test "$upstream" = "$(cat "$root/UPSTREAM_VERSION")"
url=$(sh build/upstream-release-notes-url.sh "$upstream")
test "$url" = "https://github.com/getpaseo/paseo/releases/tag/v$upstream"
check_version() {
    result=$(sh build/version.sh "$1")
    printf '%s\n' "$result"
    test "$result" = "FULL=$upstream-mavericks.$2
TAG=$upstream-mavericks.$2
RELEASE=$3"
}
check_version auto 1 yes
git tag "$upstream-mavericks.1"
check_version auto 1 no
check_version local 2 yes
printf 'PASS %s %s\n' "$upstream" "$url"
