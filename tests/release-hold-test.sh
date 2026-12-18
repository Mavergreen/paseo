#!/bin/sh
# platform: host-agnostic
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d "${TMPDIR:-/tmp}/paseo-hold.XXXXXX")
trap 'rm -rf "$work"' EXIT
python3 - .github/workflows/release.yml > "$work/version.sh" <<'PY'
import sys, yaml
with open(sys.argv[1]) as f:
    steps = yaml.safe_load(f)["jobs"]["version-check"]["steps"]
print(next(step["run"] for step in steps if step.get("id") == "ver"))
PY
cd "$work"
cat >release-decision.sh <<'DECISION'
echo version=1-mavericks.1
echo mode=local
echo publish=yes
DECISION
cat >check-release-version.sh <<'CHECK'
while [ "$#" -gt 1 ]; do
  if [ "$1" = --publishing ]; then test "$2" = "$expected"; exit $?; fi
  shift
done
exit 1
CHECK
echo 'exit 0' >check-ingredient-pins.sh
for expected in yes no; do
  if [ "$expected" = no ]; then echo held >PUBLISH_HOLD; fi
  : >outputs
  env -i PATH=/usr/bin:/bin SHIPYARD_SCRIPTS="$PWD" RUNNER_TEMP="$PWD" \
    GITHUB_OUTPUT="$PWD/outputs" GITHUB_REPOSITORY=Mavergreen/paseo \
    GITHUB_SHA=fixture GITHUB_EVENT_NAME=workflow_dispatch LOCAL_RELEASE=true \
    expected="$expected" sh version.sh
  test "$(grep '^publish=' outputs)" = "publish=$expected"
done
echo 'PASS a manual release cannot override the product hold'
