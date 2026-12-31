# Ipi

A small macOS menu bar utility built with Blood and AppKit. See your public IP, estimated location, time zone and latency. Right-click for Settings or Quit.

[Website](https://ipi.veronalabs.com/) · [Releases](https://github.com/veronalabs/ipi/releases)

Ipi is open source under the [MIT License](LICENSE).

## Install

Requires Apple silicon and macOS 15 or later. Open Ipi.dmg, drag Ipi into Applications and launch the installed copy. It can eject its own installer on launch. Preview builds are ad hoc signed and haven't been notarized. macOS may block them. [Apple's guidance](https://support.apple.com/en-us/102445)

## Network access

Ipi uses geo.wp-statistics.com to look up your IP, check connectivity and measure TCP connection time. Select IP2Location, MaxMind or DB-IP in Advanced. Location is approximate. Optional ISP details use ipapi.is, which sees your public IP when enabled. Update checks use the GitHub Releases API. Ipi doesn't require Location Services or Accessibility access.

## Build locally

On an Apple silicon Mac with Xcode command line tools and Blood 0.0.25 installed, run the following from the project root.

```sh
cd app
blood check
blood test
./build.sh
./qa.sh
../site/package.sh
```

The app is in app/build.noindex/Ipi.app and the installer is in site/Ipi.dmg.

## Delivery

GitHub Actions checks the app on pull requests and main. A version tag matching the bundle version builds and publishes the disk image and SHA-256 checksum. Pages downloads the latest stable GitHub release, verifies its SHA-256 checksum and serves the installer at https://ipi.veronalabs.com/Ipi.dmg. Both successful tag builds and manually published releases trigger deployment.
