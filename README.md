<div align="center">
  <h1>Pressure</h1>
  <p><strong>A native menu bar monitor for macOS.</strong></p>
  <p>
    <a href="https://github.com/tomfordrumm/Pressure/releases">Releases</a> ·
    <a href="#build-and-test">Build from source</a> ·
    <a href="https://github.com/tomfordrumm/Pressure/issues">Issues</a>
  </p>
  <p>
    <a href="https://github.com/tomfordrumm/Pressure/actions/workflows/ci.yml"><img src="https://github.com/tomfordrumm/Pressure/actions/workflows/ci.yml/badge.svg" alt="CI status"></a>
    <a href="LICENSE"><img src="https://img.shields.io/github/license/tomfordrumm/Pressure" alt="MIT license"></a>
    <img src="https://img.shields.io/badge/platform-macOS%2014%2B-111827" alt="macOS 14 or newer">
  </p>
</div>

Pressure puts a 0–10 load score in your menu bar. Click it to see what is
driving the score, how your Mac’s CPU, GPU, memory, and thermal state have
changed, and which apps are using the most resources.

<p align="center">
  <img src="docs/media/pressure-panel.png" width="464" alt="Pressure’s dark-mode panel showing an elevated load score, resource graphs, and five apps using sample data">
</p>

## Why Pressure

- **One glance.** The menu bar shows a score and a color. The panel explains the
  main factor behind the score.
- **Find the busiest apps.** Sort the five busiest apps by memory, CPU,
  or GPU on supported hardware. Pressure groups helper processes with their app.
- **Local by default.** Monitoring and personal achievements work without an
  account. Weekly rankings are optional.

## Features

### Live monitoring

Follow CPU, GPU, RAM, macOS memory pressure, and thermal state over the last
minute. The panel also shows current swap usage. Readings depend on the hardware
and driver. Pressure marks unavailable readings in the panel.

### App actions

Select an app and choose **Quit App** to let it exit normally. If the
app asks you to save, you can cancel and keep working. **Force Quit…** asks for
separate confirmation and can discard unsaved work.

### Sound alerts

Pressure can play a sound when load stays high or when you open another app
during sustained high load. Choose the Calm or Comic sound pack, preview both
alerts, or mute them in Settings.

### Achievements and weekly rankings

Earn personal achievements for time spent under load or at idle. Open the
trophy to see your progress, and save or share a card for an achievement you’ve
earned. You can also join weekly load and idle rankings with Macs grouped by
chip and installed RAM.

### Updates you control

Use **Check for Updates…** in the panel’s **…** menu or in Settings. Periodic
checks are off by default. You can turn them on in Settings. Sparkle verifies
the signature on the update before installing it.

## Requirements

- macOS 14 or newer
- A Mac with Apple silicon or an Intel processor

## Install

1. Download the versioned `Pressure-X.Y.Z.dmg` from [GitHub Releases](https://github.com/tomfordrumm/Pressure/releases).
2. Open the disk image and drag `Pressure.app` to Applications.
3. Eject the disk image and open Pressure. Click the score in the menu bar to
   bring back the panel.

If there’s no release listed, you can [build from source](#build-and-test).
The release workflow signs the app and DMG with Developer ID, notarizes both
with Apple, and checks them with Gatekeeper before publishing the DMG and its
SHA-256 checksum.

## Shortcuts

| Action | Shortcut |
| --- | --- |
| Open Settings | `Command-,` |
| Close the active Pressure window | `Command-W` |
| Quit Pressure | `Command-Q` |

## Privacy

Pressure keeps the recent graph history in memory and saves your personal
achievements on your Mac. It does not upload app names, process details, raw
measurements, or diagnostic logs.

Joining the rankings adds an email sign-in, a nickname, an installation ID,
your Mac’s chip and RAM, and aggregate time under load and at idle. You can
leave the rankings in the app and keep your personal achievements.

## Build and test

Build on macOS with Xcode installed. The Xcode project resolves the pinned
[Sparkle](https://github.com/sparkle-project/Sparkle) dependency on the first build.

```sh
scripts/test.sh
scripts/build.sh
open "$(cat build/artifact-path.txt)"
```

Run `scripts/package.sh` after building to create a test DMG. By default the
local build uses an ad hoc signature for development on your own Mac.

## Project docs

- [Build verification, signing, and release guide](docs/RELEASING.md)
- [Project brief](PROJECT_BRIEF.md), [technical design](docs/PROJECT.md), and [release readiness](docs/PLAN.md#s005-публичный-устанавливаемый-выпуск)
- [Leaderboard API and operations](backend/README.md)
- [Achievement artwork](Resources/Achievements/CREDITS.md) and [sound credits](Resources/Sounds/CREDITS.md)

## Reporting a problem

Open a [GitHub issue](https://github.com/tomfordrumm/Pressure/issues) with your
Pressure version, macOS version, Mac chip, and steps to reproduce.

## License

Pressure’s source code is available under the [MIT license](LICENSE). The
bundled sounds are [CC0](Resources/Sounds/CREDITS.md).
