#!/usr/bin/env bats
# platform: host-agnostic

setup() {
  export PASEO_UPDATER_APP="/Library/Application Support/Mavergreen/fixture-updater.app"
}

@test "manual checks hand off to Sparkle without Electron or daemon activity" {
  node "$BATS_TEST_DIRNAME/desktop/update.cjs"
}

@test "patch the pinned desktop updater in isolation and reject drift" {
  [ -n "${PASEO_INPUTS:-}" ] || skip "set PASEO_INPUTS to extracted build inputs"
  node "$BATS_TEST_DIRNAME/desktop/update.cjs" "$PASEO_INPUTS" "$BATS_TEST_TMPDIR"
}
