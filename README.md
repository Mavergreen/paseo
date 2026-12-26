# Paseo for Mavericks

[Paseo](https://github.com/getpaseo/paseo) (desktop app, local daemon, and `paseo` CLI) for Mac OS X 10.9.5 Mavericks.

Unofficial community port, not affiliated with Paseo.

## What you need

- [AquaWebKit](https://github.com/Wowfunhappy/WebKit/releases), a modern WebKit for 10.9. The installer refuses to continue without it. Install only its "WebKit Frameworks" choice if you want to keep your Safari.
- For the `.pkg` installer, Mavergreen’s [`openssl35`](https://github.com/Mavergreen/openssl35/releases/latest) package and the `libcxx22` package from [clang-22](https://github.com/Mavergreen/clang-22/releases/latest). (The standalone `.tar.gz` archive bundles both.)

## How to use

Install `paseo-<version>.pkg` from the [latest release](https://github.com/Mavergreen/paseo/releases/latest) for `Mavericks Paseo.app`, the `paseo` CLI, and Sparkle auto-updates, or unpack the standalone `paseo-<version>-macos-x86_64.tar.gz` archive.

- Uses upstream’s `~/.paseo` home and settings.
- Desktop updates use Sparkle instead of Electron’s updater; local Sherpa voice recognition is omitted.

## Building

```sh
shipyard-cmake --preset x86_64 && shipyard-cmake --build --preset x86_64
shipyard-ctest --preset x86_64
```
