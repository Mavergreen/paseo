# Build ingredients

| Input | Role | Version source |
| --- | --- | --- |
| [Paseo](https://github.com/getpaseo/paseo) | Intel desktop ZIP, including daemon and CLI | `UPSTREAM_VERSION` |
| Intel ZIP checksum | Bound to the bundle version | `components/paseo/version` |
| Electron-Converter | AppKit host source and conversion scripts | `components/electron-converter/version` |
| Clang 22 | Mach-O inspection and compatibility checks | `components/clang22/version` |
| Node 24 | Target daemon and desktop runtime, `bin/node` with its `libnode` | `components/node24/version` |
| OpenSSL 3.5 | Intel libraries bundled in the standalone app and supplied by the managed dependency after installation | `components/openssl35/version` |
| libcxx22 | The C++ library Node uses, bundled in the standalone app and supplied by the managed dependency after installation; its tag is a clang-22 release | `components/libcxx22/version` |
| Go 1.26 | Linux x86_64 or Apple Silicon cross compiler, or native Intel Mac compiler for shipped esbuild | `components/go126/version` |
| esbuild and golang.org/x/sys | Target JavaScript build tool and its module, at the esbuild version upstream Paseo bundles | `components/esbuild/version` |
| node-pty and node-addon-api | Terminal addon source and headers | `components/node-pty/version` |

esbuild follows upstream Paseo, which ships esbuild's JavaScript API at one version; that API refuses to start a binary of any other version, and plugins compile through it. So Renovate does not track esbuild on its own. A Paseo update that moves its bundled esbuild fails the build in `packaging/desktop.cjs`, naming the `VERSION` to set, and the pins bot refreshes the hashes.

Shipyard supplies the SDK and compatibility checks. The build also requires
host Node and Python with the tarfile data filter. The target needs openssl35, libcxx22 and user-installed AquaWebKit.

## Node inside the app

The app carries `node` and `libnode` side by side in `Contents/Resources`, both from the one pinned nodejs-24
package, in the pkg as well as the standalone archive. The pkg does not require node24, so updating node24
cannot change the Node under a running Paseo, and Paseo always runs the Node it was tested with. The cost is
that a Node security fix reaches Paseo users only through a Paseo release, so a node24 bump must not sit.

openssl35 and libcxx22 sit beside them: folders in the archive, links to the installed products in the pkg.
`packaging/macos/archive.sh` points Node's library search paths at them with install_name_tool.
`packaging/paseo.requires` holds the pkg's floors, which `build/check-floors.py` compares with the pinned
node24's own `requires`; a node24 bump that raises one fails the build until Paseo's follows.

Node's startup snapshot is not carried: nodejs-24 generates `lib/node/startup.blob` on the Mac it is installed
on, so its package holds none, and Node starts without it.

Revisit when nodejs-24 publishes a standalone archive with relative library search paths: bundle that and drop
the install_name_tool step.

## Paseo 0.23.0 theme notices

In the converted app's `Contents/Resources/app.asar/node_modules/@pierre/highlights`,
`grep -E '"(license|version)"' package.json` showed `apache-2.0` and `0.7.0`.
`head -2 LICENSE.md` showed Apache License, Version 2.0, January 2004.
`grep '^## ' NOTICE.md` listed Sources, MIT themes and Apache-2.0 themes.
Keep both files in place and accept the lowercase spelling for this package.

## Redistribution review for Paseo 0.21.5

From the converted app's `Contents/Resources`,
`head -8 app.asar/node_modules/@getpaseo/server/LICENSE` identifies Apache
2.0 and leaves third-party components under their own terms.
`packaging/macos/notices.sh` collects licenses in `ThirdPartyNotices` and
checks for the Electron, Chromium and two built-in plugin notices in place.

`@anthropic-ai/claude-agent-sdk` (0.3.326) is retained verbatim as shipped in
upstream Paseo's Intel desktop ZIP, with its `LICENSE.md` preserved in
`ThirdPartyNotices/LICENSE.Claude-Agent-SDK`.

The conversion omits `electron-updater`, `lazy-val`, `sherpa-onnx-node` and
`sherpa-onnx-darwin-x64`. In the original converted app directory,
`rg -l --no-ignore 'lazy-val' -g package.json` returned only `electron-updater`
and `lazy-val`; Sparkle replaces the desktop updater and local Sherpa voice is
disabled on 10.9. Scanning all remaining `package.json` files in
`app.asar/node_modules` found only standard permissive licenses alongside the
Claude Agent SDK above, with supplemental notices added in `ThirdPartyNotices`
for packages lacking a bundled license file. `app-dist` retains its inline
`@license`/`/*!` banners (plus KaTeX and KaTeX-fonts notices in
`ThirdPartyNotices`), and `builtin-plugins` is copied unchanged with its
bundled license files verified.

For [Apache 2.0 section 4](https://www.apache.org/licenses/LICENSE-2.0#redistribution),
`sh tests/conversion-test.sh "$PASEO_INPUTS" "$runtimes"` checks change
notices on patched app JavaScript, the CLI entry point, renderer and plist.

### Supplemental license sources

- [KaTeX fonts](https://github.com/KaTeX/katex-fonts/blob/56e79c93c88c9054b017cc92e496b383e0bf82d7/LICENSE)

Recheck `packaging/macos/licenses` when updating the desktop ZIP.
`grep -Eo '0\.16\.[0-9]+' app-dist/_expo/static/js/web/katex-*.js`
returned 0.16.47. The other versions below come from the bundled
`package.json` files. For npm releases with a source revision,
`curl -fsSL https://registry.npmjs.org/NAME/VERSION` returned the
`gitHead` used in each linked commit.

- [KaTeX 0.16.47](https://github.com/KaTeX/KaTeX/blob/v0.16.47/LICENSE)
- [@opencode-ai/sdk 1.14.46](https://github.com/anomalyco/opencode/blob/v1.14.46/LICENSE)
  and [@opencode client, protocol and schema 2.0.10](https://github.com/anomalyco/opencode/blob/v2.0.10/LICENSE)
- [@xterm/headless 6.1.0-beta.334](https://github.com/xtermjs/xterm.js/blob/08829c7eb6279dda2a9e86df901353a1a89858ca/LICENSE)
  and [@xterm/addon-serialize 0.14.0](https://github.com/xtermjs/xterm.js/blob/f447274f430fd22513f6adbf9862d19524471c04/LICENSE)
- [standardwebhooks 1.0.0](https://github.com/standard-webhooks/standard-webhooks/blob/929bf0c1928b188287eaf88d0a9f0a4e87df6499/libraries/LICENSE)
- [msgpackr-extract Darwin x64 3.0.4](https://github.com/kriszyp/msgpackr-extract/blob/71def7bd969e5c88d2c918e0d81ee2ba3155d19c/LICENSE)
- [cookie-signature 1.0.7, License section](https://github.com/visionmedia/node-cookie-signature/blob/432ea0c14fbdd8d24354820faff2c6f6d2426757/Readme.md#license)

## Versioning

- port

## Declared state

- upstream: UPSTREAM_VERSION
- clang22: components/clang22/version
- electron-converter: components/electron-converter/version
- esbuild: components/esbuild/version
- go126: components/go126/version
- libcxx22: components/libcxx22/version
- node-pty: components/node-pty/version
- node24: components/node24/version
- openssl35: components/openssl35/version
- paseo: components/paseo/version

## Trust

- trust: deviates: QUEUE 1: Packaged Node and WebKit still need the ca-certs consumer table.

## Carried workarounds

- `packaging/desktop.cjs` patches Electron-Converter's `runtime/js/channel.js`
  so `callSync` bails out returning `null` when the IPC socket has pending
  async writes (`writableLength > 0` or `_handle.writeQueueSize > 0`), sleeps
  2 ms via `Atomics.wait` on `EAGAIN` instead of busy-spinning at 100% CPU,
  decodes chunks with `StringDecoder`, and tracks `syncDepth`/`syncWaiters` for
  re-entrant calls. Without it, periodic `callSync` callers (such as Paseo's
  5 s `desktop_get_system_idle_time` poll) queue behind >8 KB `window.send`
  writes on 10.9's default 8,192-byte `AF_UNIX` buffer and block libuv from
  flushing them, pegging the Node main process at 100% CPU and expiring the
  daemon lease (Paseo queue item 14). Exit: Electron-Converter ships the shared
  IPC backpressure fix or Recaulk's Electron runtime replaces Electron-Converter;
  then delete the edit, `tests/desktop/channel.cjs`, and its line in
  `tests/conversion-test.sh`.

- `packaging/desktop.cjs` skips Paseo's Chromium compositor watchdog on AquaWebKit.
  In the installed .12 app's Contents/Resources, `grep -nE 'FRAME_PROBE_INTERVAL_MS|isVisible|isMinimized' app/dist/window/compositor-watchdog/index.js`
  showed a 2000 ms probe checking window state. `grep -n 'window.state' runtime/electron/browser-window.js`
  showed `callSync`. Under IPC backpressure these polls can stall the main process
  (Paseo queue item 14). Remove the edit and the watchdog assertion in
  `tests/conversion-test.sh` when upstream drops the watchdog or the replacement
  runtime passes the queued backpressure regression with the watchdog enabled.

- `packaging/app-region-shim.js` maps React's `style.WebkitAppRegion` onto
  `-webkit-dashboard-region`, which is what the title bar's drag area sets. Electron-Converter's runtime
  mirrors only `webkitAppRegion`. Exit: Recaulk's Electron runtime, which replaces Electron-Converter,
  handles the capitalised spelling, as Recaulk queued on 2026-12-22 ("Electron runtime: mirror
  `style.WebkitAppRegion` (capital W) to a drag region").
  Then delete the shim, its test and its line in `packaging/renderer.cjs`.
- `packaging/codex-release.cjs` compares a Mavergreen codex-cli with the `latest.json` of its
  `codex-builds` channel, which `codex update` installs from, instead of openai/codex's latest
  release. Exit: Paseo lets an installation name its own release channel.
- `packaging/renderer.cjs` saves image bytes through Paseo's `write_attachment_base64` command instead
  of `write_attachment_bytes`. Electron-Converter's bridge is JSON, so a `Uint8Array` arrives as a plain
  object and Paseo refuses it. Exit: Recaulk's Electron runtime carries typed arrays over IPC. Then
  delete the edit; `tests/attachment-bytes.sh` sends its bytes through JSON and goes with it.

## Conformance deviations

- standalone-install-name:*/libcxx22/lib/libc++abi.1.dylib: libcxx22 keeps libc++abi's absolute install name so a process loads one libc++abi, and its companion loads it through @loader_path. Retire with clang-22's own deviation of the same name.
- cxxabi:paseo-*/Mavericks?Paseo.app/Contents/Resources/libcxx22/lib/libc++abi.1.dylib: the archive carries one byte-identical copy of the family's C++ ABI forwarding library, which Node loads through the bundled libc++; exit: retire with libcxx22's own declaration.

## External prerequisites

Check the target receipt and WebKit framework because the external prerequisite has no Shipyard product identity. Retire this check if the family supports an equivalent target-volume prerequisite.

In the [10.9.5 guest](https://github.com/Mavergreen/paseo/actions/runs/50341551190),
`sh tests/qualify-stock.sh --disposable-stock-guest` passed the missing-WebKit
refusal check and `sh tests/qualify-installed.sh --disposable-provisioned-guest`
reported successful installation and same-version refusal after provisioning.
No WebKit version floor is configured.
