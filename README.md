# Ipi

A small macOS menu bar utility built with Blood and AppKit. See your public IP, estimated location, time zone and latency. Right-click for Settings or Quit.

[Website](https://ipi.veronalabs.com/) · [Releases](https://github.com/veronalabs/ipi/releases)

Ipi is open source under the [MIT License](LICENSE).

## Install

Requires Apple silicon and macOS 15 or later. Open Ipi.dmg, drag Ipi into Applications and launch the installed copy. It can eject its own installer on launch. Preview builds are ad hoc signed and haven't been notarized. macOS may block them. [Apple's guidance](https://support.apple.com/en-us/102445)

## Network access

Ipi uses geo.wp-statistics.com to look up your IP, check connectivity and measure HTTPS response time. Select IP2Location, MaxMind or DB-IP in Advanced. Location is approximate. Ipi checks ipify for the other public address family. The More info control below latency shows the local IP and active interface side by side. Optional ISP details use ipapi.is, which sees your public IP when enabled. Update checks use the GitHub Releases API. Ipi doesn't require Location Services or Accessibility access.

Ipi samples HTTPS response time with a HEAD request over a reusable connection every two seconds while the panel is open or the menu bar shows latency. After a failed probe, the menu bar keeps the last successful reading at full contrast. Its tooltip identifies it as the last measurement and the panel shows its age. Ipi clears it when the network or public IP changes. Ipi skips overlapping probes and pauses sampling offline or while the display sleeps. Opening the panel shows cached results. Ipi checks your IP when macOS reports a network change, when the Mac wakes, or when you click the refresh icon. A VPN that changes its exit server silently may require a manual check. Ipi shows the public address seen on its own connection.

In Settings → General, enable **Sync Mac time zone with IP** to apply the current IP’s estimated time zone and update it when your public IP changes. macOS may request administrator approval when the time zone changes. If sync fails, turn the option off and on to retry.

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
