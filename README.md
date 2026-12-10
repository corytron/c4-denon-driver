# RealAVR for Denon AVR-X2600H

[![CI](https://github.com/corytron/c4-denon-driver/actions/workflows/ci.yml/badge.svg)](https://github.com/corytron/c4-denon-driver/actions/workflows/ci.yml)
[![Changelog](https://img.shields.io/badge/changelog-CHANGELOG.md-blue)](CHANGELOG.md)
[![License](https://img.shields.io/github/license/corytron/c4-denon-driver)](LICENSE)

**Documents:** [Changelog](CHANGELOG.md) · [Current state](docs/status.md) ·
[Design notes](docs/README.md) ·
[Contributing](CONTRIBUTING.md) · [Security policy](SECURITY.md) ·
[Code of conduct](CODE_OF_CONDUCT.md) · [License](LICENSE) and [notice](NOTICE)

> **No release yet.** The driver is built and is in hardware testing on the
> author's house (a test install beside the stock driver). Some checks are
> still open, and [`docs/status.md`](docs/status.md) says which. Until a
> release exists, the only way to get the driver is to build it (below).

A free, open-source Control4 DriverWorks driver for the **Denon AVR-X2600H**
A/V receiver. It controls the receiver over the local network: telnet on
port 23, plus the receiver's own Web Setup page for a few settings telnet
cannot reach. One package, `realavr_x2600h.c4z`, makes the receiver an
ordinary Control4 receiver, with a tuner and the HEOS Music and Bluetooth
sources, that you program in Composer Pro like any other. Nothing leaves the
local network: no cloud account, no internet access.

An independent personal project for one Control4 home, offered as is. It is
meant to replace Denon's own Control4 driver for this receiver.

## What it adds over the stock driver

The aim is to do everything the stock driver does, and then:

- **It reports what the receiver really does.** Surround mode, tone and other
  settings changed from the receiver's remote or front panel show up in
  Control4 as variables, events and conditionals. Nothing is set from what
  was sent.
- **Discrete programming commands** for functions the stock driver leaves
  out: sleep timer, channel and subwoofer levels, dialogue level, lip-sync
  delay, Quick Select store, the full surround-mode list, video processing
  mode and more.
- **One connection, kept healthy.** The receiver accepts a single telnet
  client. The driver spaces and merges its commands, watches the link with a
  heartbeat, and reconnects with backoff.
- **It follows the receiver on the network.** Bind it by its discovered
  (SDDP) entry, as with the stock driver, and it follows address changes. It
  shows the receiver's model, serial number and firmware, and waits for your
  click before it controls a different receiver.
- **On-screen pop-ups under control** (optional): where the volume bar shows,
  per input whether the receiver or the source draws it, and the Info,
  Now Playing and notification banners.
- **Front panel follows the room's light** (optional): the receiver's display
  follows the ambient light sensor of a Control4 dimmer or switch in the room.
- **Volume on the stock driver's scale**, so programming, scenes and room
  presets keep their meaning when you move from it.

## Requirements

- A Denon AVR-X2600H on the same network as the controller, with network
  control on. Other models are not supported.
- A Control4 controller on OS 3.3.0 or newer (the driver's declared minimum).
  The house runs OS 3.4.3; OS 4.x is a target, not yet tried.
- Composer Pro to add the driver and make the connections.
- The receiver's telnet connection must be free: only one client can use it at
  a time, so the stock driver must not be connected at the same moment.

## Installation

The dealer manual is the driver's own Documentation tab in Composer; its
source is
[`src/realavr_x2600h/www/documentation.html`](src/realavr_x2600h/www/documentation.html).
In short:

1. Add `realavr_x2600h.c4z` in Composer Pro (Driver ▸ Add or Update Driver).
2. Bind the receiver on the Network tab by its SDDP entry.
3. Make the audio and video connections and bind the room.
4. Leave the stock driver unbound (disconnect it first), then check the
   Connection property.

The manual's chapters give each step, the properties, and how to move from the
stock driver. Always update the driver in place; do not delete and re-add it.

## Build from source

```
tools/check.sh     # luacheck, busted, ruff and a build: the check CI runs
tools/build.sh     # writes build/realavr_x2600h.c4z
```

Run `tools/check.sh` before every commit. `tools/avrsim.sh` runs a GPU
simulation of the session layer and needs a CUDA machine; it is not part of the
required check. The build stamps the driver's version with the commit count.

## How the project runs

- Everything goes through GitHub. Work starts as an
  [issue](https://github.com/corytron/c4-denon-driver/issues) on the project
  board "Denon AVR driver"; a branch and a pull request close it. `main` takes
  pull requests only, and CI must pass.
- [`CHANGELOG.md`](CHANGELOG.md) lists what each release changes; its
  `Unreleased` section collects the next one.
- Releases are GitHub releases tagged `vX.Y`, with the `.c4z` attached;
  prereleases for testers are `vX.Y-beta.N`. Each X.Y release has a codename,
  and its notes open by explaining it.
- Each feature has a written contract under [`docs/`](docs/README.md) before
  its code, with the lifecycle corner cases of the receiver and of Control4.
- [`CONTRIBUTING.md`](CONTRIBUTING.md) says how to help;
  [`SECURITY.md`](SECURITY.md) says how to report a vulnerability privately.

## Clean room

RealAVR is written from the receiver's own interfaces, public documentation
and observation of the receiver. It copies nothing from Denon's Control4
driver and does not describe how that driver is built. Control4's SDK
documentation and libraries are read as references and never vendored.

## License, trademarks and provenance

Licensed under the [Apache License 2.0](LICENSE); see [`NOTICE`](NOTICE).

Not affiliated with, endorsed by or supported by Denon, Sound United, D&M
Holdings or Snap One. Denon is a trademark of Sound United, LLC; Control4 is a
trademark of Snap One, LLC.
"RealAVR" is this project's own name; "Denon" only names the receiver it
controls.
