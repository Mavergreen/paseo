# platform: host-agnostic
: "${MAVERICKS_ROOT:=$(git rev-parse --show-toplevel)}"
export MAVERICKS_ROOT
export MAVERICKS_UPSTREAM_FILE="$MAVERICKS_ROOT/UPSTREAM_VERSION"
. "$MAVERICKS_ROOT/build/msc.sh"
. "$SHIPYARD/lib.sh"
