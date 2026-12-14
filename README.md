# RealAVR for Denon AVR-X2600H

<img src="src/realavr_x2600h/www/icons/device/experience_512.png" alt="The driver's icon: a low-poly picture of the AVR-X2600H receiver" width="128" align="right">

[![CI](https://github.com/corytron/c4-denon-driver/actions/workflows/ci.yml/badge.svg)](https://github.com/corytron/c4-denon-driver/actions/workflows/ci.yml)
[![Changelog](https://img.shields.io/badge/changelog-CHANGELOG.md-blue)](CHANGELOG.md)
[![License](https://img.shields.io/github/license/corytron/c4-denon-driver)](LICENSE)

**Documents:** [Dealer manual](src/realavr_x2600h/www/documentation.html)
(the driver's Documentation tab) · [Changelog](CHANGELOG.md) ·
[Current state](docs/status.md) · [Design notes](docs/README.md) ·
[Contributing](CONTRIBUTING.md) · [Security policy](SECURITY.md) ·
[Code of conduct](CODE_OF_CONDUCT.md) · [License](LICENSE) and [notice](NOTICE)

> **No release yet.** The driver is built and is in hardware testing on the
> author's house (a test install beside the stock driver). Some checks are
> still open, and [`docs/status.md`](docs/status.md) says which; OS 4.x has
> not been tried. Until a release exists, the only way to get the driver is
> to build it (see [Download](#download)). Keep a Composer backup before you
> install it.

A free, open-source Control4 DriverWorks driver for the **Denon AVR-X2600H**
A/V receiver. It controls the receiver over the local network: telnet on
port 23, plus the receiver's own Web Setup page for a few settings telnet
cannot reach. One package, `realavr_x2600h.c4z`, makes the receiver an
ordinary Control4 receiver, with a tuner and the HEOS Music and Bluetooth
sources, that you program in Composer Pro like any other. Nothing leaves the
local network: no cloud account, no internet access.

An independent personal project for one Control4 home, offered as is. It is
meant to replace Denon's own Control4 driver for this receiver. It is not
affiliated with, endorsed by or supported by Denon, Sound United, D&M
Holdings or Snap One (Control4); see
[License, trademarks and provenance](#license-trademarks-and-provenance).
To try it: [what you need](#what-you-need), [download](#download),
[install](#install-in-composer-pro).

## What it does

### The driver

| Driver | Package | What it is in Control4 |
| --- | --- | --- |
| **RealAVR for Denon AVR-X2600H** | `realavr_x2600h.c4z` | One device per receiver, added in the receiver's room: a *receiver* device with a *tuner* and two *media player* sources (HEOS Music and Bluetooth) beside it. Rooms turn the main zone or Zone 2 on and off, pick its inputs and set volume and mute; the rest is in Programming. |

### What it adds over the stock driver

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

## Status and compatibility

[`docs/status.md`](docs/status.md) is the one-page current state: what the
house runs, which hardware checks passed or are open, and what is open. Every
open item is an [issue](https://github.com/corytron/c4-denon-driver/issues);
what each release changes is in the [changelog](CHANGELOG.md).

### What you need

The [dealer manual](src/realavr_x2600h/www/documentation.html), chapter 2,
has the details.

- A Denon AVR-X2600H on the same network as the controller, with network
  control on. Other models are not supported.
- A Control4 controller on OS 3.3.0 or newer (the driver's declared minimum).
  The house runs OS 3.4.3; OS 4.x is a target, not yet tried.
- Composer Pro to add the driver and make the connections.
- The receiver's telnet connection must be free: only one client can use it at
  a time, so the stock driver must not be connected at the same moment.

### Limits

- One telnet client at a time; the driver cannot read or change the
  receiver's *Network Control* setting, which must stay *Always On*.
- A command the receiver does not confirm is named in **Last Refused** and is
  not retried.
- HEOS Music and Bluetooth take transport keys but show no track.
- The receiver's second HDMI output is not offered.
- A change to the driver's capabilities needs a controller reboot from System
  Manager; the changelog says when a release needs it.
- Not yet confirmed on hardware: Zone 2, OS 4.x, the front panel following a
  room's light, and the speaker-layout read behind the surround modes.
- A personal project, offered as is: there is no support obligation, and
  your Control4 dealer may not support third-party drivers. Try it on a test
  system first and keep a Composer backup.

## Download

There is no release yet. When there is one, the releases are on the
[Releases page](https://github.com/corytron/c4-denon-driver/releases), tagged
`vX.Y` with `realavr_x2600h.c4z` attached; prereleases for testers are tagged
`vX.Y-beta.N`. Each X.Y release has a codename, and its notes open by
explaining it. Until then, build the package yourself
([Build from source](#build-from-source)); the build stamps the driver's
version, the **Driver Version** in Composer, with the commit count.

## Install in Composer Pro

The **Documentation** tab of the device is the dealer manual; its chapters 3
to 5 are the long version of these steps.

1. Add `realavr_x2600h.c4z` in Composer Pro (**Driver > Add or Update Driver
   or Agent...**), then add **RealAVR for Denon AVR-X2600H** to the
   receiver's room from the Items pane's **Search** tab.
2. Bind the receiver on the Network tab by its SDDP entry.
3. Make the audio and video connections, bind the three internal links
   (Tuner Out, HEOS Music Out, Bluetooth Out) by hand, and bind the room.
4. Leave the stock driver unbound (disconnect it first), then check the
   **Connection** property: it reads `Connected`.

### Updating

Always update the driver in place: install the new package through **Driver >
Add or Update Driver or Agent...**; every existing device keeps its bindings
and programming. Do not delete and re-add it. A build that changes the
driver's capabilities makes Composer ask *Restart Director?*; answering Yes
does not load it, so reboot the controller from System Manager (chapter 16 of
the manual).

## Use it

- **On Navigators** the receiver shows power, input, volume, mute, surround
  mode, bass and treble, and the tuner, with HEOS Music and Bluetooth as
  one-tap sources; everything comes back from the receiver.
- **In programming** the device has 54 commands, 53 variables, 53 events and
  37 conditionals (manual chapter 13), and four actions: Reconnect, Receiver
  Standby, Refresh State and Confirm New Receiver (chapter 12).
- **Settings.** The properties yours to set are the timing and volume
  settings (Command Spacing, Input Change Pause, Power On Pause, Max Volume,
  the volume steps and ramp rate, Standby When All Zones Are Off), the
  on-screen display settings, Panel Follows Room Light, and Debug Mode
  (diagnostics only); the driver writes the rest (chapter 11).
- **Moving from the stock driver** is a step-by-step procedure with a way
  back (chapter 5 of the manual).

## Documentation

- **In Composer.** The device's Documentation tab is the dealer manual
  (`src/realavr_x2600h/www/documentation.html`): installation, connections,
  replacing the stock driver, what the driver does, every property, action
  and Programming item, troubleshooting, limits and a glossary.
- **[`CHANGELOG.md`](CHANGELOG.md)**: what each release changes.
- **[`docs/status.md`](docs/status.md)**: what runs and what is open.
- **[`docs/`](docs/README.md)**: the design notes behind the driver: the
  contracts, the edge-case notes and the research.

## Help and security

### Troubleshooting

Start with the **Connection** property, then the manual's chapter 14:

- the texts the properties can show (Connection, Receiver Identity, Last
  Refused, Speaker Layout, On-Screen Display, Room Light) and what to do
  about each;
- the symptoms: the room on the wrong input, no input switching after an
  update, another client holding the receiver, a source that cannot be
  selected, no picture or sound.

### Reporting a problem

Open an [issue](https://github.com/corytron/c4-denon-driver/issues) (the
bug report form asks for what is needed): the **Driver Version**, the
receiver's **Firmware**, your controller's OS version, what you did and what
happened, and, with **Debug Mode** On, the driver's log. Replace every
address, serial number and room name with the placeholders
[`CONTRIBUTING.md`](CONTRIBUTING.md) lists.

### Security

Report anything security-sensitive privately, never in a public issue:
[`SECURITY.md`](SECURITY.md) says how.

## Contributing

Bug reports and pull requests are welcome;
[`CONTRIBUTING.md`](CONTRIBUTING.md) says how to help and what a contribution
has to respect. Everyone taking part follows the
[code of conduct](CODE_OF_CONDUCT.md).

### Build from source

```
tools/check.sh     # luacheck, busted, ruff and a build: the check CI runs
tools/build.sh     # writes build/realavr_x2600h.c4z
```

Run `tools/check.sh` before every commit. `tools/avrsim.sh` runs a GPU
simulation of the session layer and needs a CUDA machine; it is not part of the
required check. The build stamps the driver's version with the commit count.

### Repository layout

```
src/realavr_x2600h/   driver.lua, driver.xml, dn/ (the driver's modules), www/ (documentation.html, icons)
tests/                busted specs, with a fake C4 runtime and a fake receiver
tools/                check.sh, build.sh and the checks of the Programming surface
docs/                 design notes, research, reviews and status
```

### How a change reaches the house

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

## License, trademarks and provenance

Licensed under the [Apache License 2.0](LICENSE); see [`NOTICE`](NOTICE). The
software is provided "AS IS", without warranties or conditions of any kind.

Not affiliated with, endorsed by or supported by Denon, Sound United, D&M
Holdings or Snap One. Denon is a trademark of Sound United, LLC; Control4,
Composer and DriverWorks are trademarks of Snap One, LLC.
"RealAVR" is this project's own name; "Denon" only names the receiver it
controls.

**Clean room.** RealAVR is written from the receiver's own interfaces, public
documentation and observation of the receiver. It copies nothing from Denon's
Control4 driver and does not describe how that driver is built. Control4's SDK
documentation and libraries are read as references and never vendored.
