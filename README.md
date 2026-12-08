# RealAVR for Denon AVR-X2600H

A free, open-source Control4 driver for the **Denon AVR-X2600H** receiver, over
its local network control (telnet, port 23). It aims to do everything the
receiver's stock Control4 driver does, and also:

- reports what the receiver really does (surround mode, tone, Audyssey and
  other settings changed from its remote or front panel), as Control4
  variables, events and conditionals;
- gives discrete programming commands for the functions the stock driver
  leaves out (sleep timer, channel and subwoofer levels, dialogue level,
  lip-sync delay, Quick Select store, the full surround-mode list, video
  processing mode and more).

**Status:** design. Nothing is released yet; see [`docs/status.md`](docs/status.md).

**Documents:** [Changelog](CHANGELOG.md) · [Design notes](docs/README.md) · [Notice](NOTICE)

Not affiliated with Denon, Sound United or Snap One. Denon is a trademark of
Sound United, LLC; Control4 is a trademark of Snap One, LLC. Apache-2.0.
