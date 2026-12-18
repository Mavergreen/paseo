# Build ingredients

| Input | Role | Version source |
| --- | --- | --- |
| [Paseo](https://github.com/getpaseo/paseo) | Intel desktop ZIP, including daemon and CLI | `UPSTREAM_VERSION` |
| Intel ZIP checksum | Bound to the bundle version | `components/paseo/version` |
| Electron-Converter | AppKit host source and conversion scripts | `components/electron-converter/version` |
| Clang 22 | Mach-O inspection and compatibility checks | `components/clang22/version` |
| Node 24 | Target daemon and desktop runtime | `components/node24/version` |
| OpenSSL 3.5 | Intel libraries bundled in the standalone app and supplied by the managed dependency after installation | `components/openssl35/version` |
| Go 1.26 | Linux x86_64 or Apple Silicon cross compiler, or native Intel Mac compiler for shipped esbuild | `components/go126/version` |
| esbuild and golang.org/x/sys | Target JavaScript build tool and its module | `components/esbuild/version` |
| node-pty and node-addon-api | Terminal addon source and headers | `components/node-pty/version` |

Shipyard supplies the SDK and compatibility checks. The build also requires
host Node and Python with the tarfile data filter. The target needs openssl35 and user-installed AquaWebKit.

Keep the converter dedication, esbuild MIT notice, Go and x/sys notices,
Node license and upstream plugin and native module notices with the payload.
Collection and redistribution review are incomplete. Publication stays held.

## Versioning

- port

## Declared state

- upstream: UPSTREAM_VERSION
- clang22: components/clang22/version
- electron-converter: components/electron-converter/version
- esbuild: components/esbuild/version
- go126: components/go126/version
- node-pty: components/node-pty/version
- node24: components/node24/version
- openssl35: components/openssl35/version
- paseo: components/paseo/version

## Trust

- trust: deviates: QUEUE 1: Packaged Node and WebKit still need the ca-certs consumer table.

## Conformance deviations

- standalone-text:Mavericks?Paseo.app/Contents/Resources/app.asar/node_modules/@getpaseo/server/dist/server/server/agent/mavergreen-update.mjs: Recognize managed provider commands so Paseo cannot overwrite their installations. Remove when providers advertise update ownership.

- hold: Pending qualification and redistribution review until the maintainer authorizes publication.

- on-target:desktop: GUI, approvals and real upgrades need a disposable AquaWebKit desktop session before lifting the hold.

## External prerequisites

Check the target receipt and WebKit framework because the external prerequisite has no Shipyard product identity. Retire this check if the family supports an equivalent target-volume prerequisite.

The framework signature is provisional. Before registry paths were injected at packaging time, on one 10.9.5 machine,
`ROOT='' sh packaging/macos/preinstall-hook.sh` exited 0. The stock VM and
second installation are UNVERIFIED. No WebKit version floor is configured.
