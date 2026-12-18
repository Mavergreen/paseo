# Paseo for Mavericks

**This README has not been read or edited by a human yet.** The first release needs that review.

This unofficial community port of [Paseo](https://github.com/getpaseo/paseo) targets
Intel Macs running Mac OS X 10.9.5. The package includes Mavericks Paseo.app,
the local daemon and the `paseo` CLI. Users must install AquaWebKit separately. This project has no affiliation with upstream Paseo.

The port is unpublished. Keep `PUBLISH_HOLD` in place until the maintainer
authorizes publication after Mavericks qualification and redistribution review.

## Check the package version

With Git and Mavergreen Shipyard installed, run `sh tests/version-test.sh`.
Run `sh build/version.sh auto` for the current package version or
`sh build/version.sh local` for the next rebuild of the same upstream.

## Current scope

The Linux build produces a standalone archive and derives the installer
from it. The archive carries Intel OpenSSL libraries. The installer uses
the Mavergreen openssl35 dependency and adds Sparkle. Both forms require
[AquaWebKit](https://github.com/Wowfunhappy/WebKit). The installer refuses
a stock Mavericks system without it. Starting the real app may cause
provider discovery to launch installed tools.

The [Mavericks qualification run](https://github.com/Mavergreen/paseo/actions/runs/50326160303)
tested the standalone CLI and terminal, package installation, desktop
window, managed daemon, quit and reconnect with a pending approval.
It also tested package upgrades and downgrade refusal. These checks ran
in an isolated guest with a simulated agent. Live providers, relay
pairing and the full interactive Sparkle update remain unverified.

- The product uses the upstream home and settings. A missing relay preference
  defaults to off. The app may still use an existing explicit opt-in.
- The package owns the CLI. Setup uses the bundled command and leaves shell
  startup files and other commands on PATH alone.
- Manual checks in the installed app open the family Sparkle updater. The package stages
  a scheduled check. Electron downloads and install-on-quit are disabled.
  Opening the updater conveys no information about update availability.
  Standalone copies direct users to the [Paseo releases page](https://github.com/Mavergreen/paseo/releases).
- If a running desktop-managed daemon has a different version, Desktop asks
  before restarting it. Keep Running is the default because a restart can
  interrupt work and pending approvals. Restart Daemon requests terminal
  preservation. Older daemons may close terminals. Desktop leaves separately
  managed daemons alone during version checks.
- Upgrade support is under qualification. A requested Sparkle install asks
  the open desktop for confirmation. Keep Running cancels the handoff.
  Desktop checks its managed daemon for work and pending approvals before
  requesting a stop with terminal preservation. Separately started daemons
  must be stopped by their owner. Direct package installs never ask a
  running daemon to stop.
- Packages require a newer family version and a managed installation that
  supports launch locking. Legacy test builds and incomplete installations
  cannot be upgraded in place. An interrupted installation can leave launches
  disabled. Recovery and the complete Sparkle flow remain UNVERIFIED.
- The host restricts privileged documents to local app routes. Popups and
  hosted browser views are disabled. Deep links with escaped or dotted path
  segments are unsupported. WebKit navigation and bridge timing are UNVERIFIED.
- Local Sherpa voice and native msgpackr acceleration are omitted. Terminal
  support requires the rebuilt node-pty addon and helper. The standalone terminal passed
  an offline PTY round trip on Mavericks.
- For recognized Mavergreen Claude Code, Codex and Pi installations, the
  converted server directs users to the family release page and suppresses
  direct updates. Compound commands and ambiguous overrides require manual
  updates. This policy applies to the converted daemon. Existing servers and
  third-party plugin implementations keep their own behavior.

## Developer checks

1. Run `sh tests/version-test.sh`, `sh tests/inputs-test.sh`,
   `sh tests/runtime-test.sh`, `sh tests/conversion-test.sh` and
   `sh tests/test-lifecycle.sh` for offline fixtures.
2. Run `bats tests/test_hooks.bats tests/test_pkg.bats tests/test_updates.bats` on Linux or macOS. The
   generated script test needs a Shipyard with the Paseo registry row and
   `--preflight-hook`.
3. The default builder is x86_64 Linux. Use Shipyard with the Paseo registry,
   app dependency and preflight changes, Node 24, Python with PyYAML and tarfile's data filter, Bats,
   OpenSSL CLI and a host C compiler. On Ubuntu, install python3-seccomp
   for the system Python. Run `sh build/check.sh` to cross-build the
   Mavericks app and check the package. Look in the build directory’s `dist/` for
   `paseo-<version>-macos-x86_64.tar.gz` and `paseo-<version>.pkg`. Test the packaged Node on Mavericks with
   `sh tests/trust-test.sh "/path/to/Mavericks Paseo.app/Contents/Resources/node"`.
4. For the provider regression alone, run
   `sh tests/provider-updates.sh "/path/to/Mavericks Paseo.app"`.
   The fixture supplies temporary provider commands with network access denied.
5. With extracted build inputs, run `sh tests/navigation-test.sh "$PASEO_INPUTS"`
   and `PASEO_INPUTS="$PASEO_INPUTS" bats tests/test_updates.bats`. With a
   converted app, run `sh tests/test-desktop.sh setup "$app"` and
   `node tests/desktop/update-renderer.cjs "$app"`. These tests use fixtures.
   Confirm the updater key against the intended release signer and test Sparkle
   on Mavericks, including offline errors and overlapping checks.

Before distribution, qualify the host, CLI, certificate handling, navigation,
voice controls, approvals and reconnect, provider integrations, relay, and live
upgrades. Complete the [redistribution review](INGREDIENTS.md) before lifting the hold.
