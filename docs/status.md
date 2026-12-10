# Status

2026-12-10. **Built and in hardware testing; not released.** No release or
tag exists yet. Board: GitHub project 7 "Denon AVR driver".

## What runs on the house

- A **test install of build 45**, bound to the receiver's SDDP entry on the
  Network tab. It was made beside Denon's driver, which is still in the
  project, **unbound** (the receiver takes one telnet client at a time).
- The Composer project is **not saved** with the cut-over yet.
- A change to the driver's capabilities needs a controller reboot from System
  Manager; build 45's capability fix was loaded that way.

## What is built

Session layer (#9, #12), receiver proxy (#15), Denon's volume scale (#18),
stage 3: surround, tone, tuner, Programming surface (#20), stage 3b: SDDP
binding and receiver identity (#21), front panel follows the room's light
(#25), on-screen displays (#28). The audio inputs no longer offer HDMI (#41).
[`CHANGELOG.md`](../CHANGELOG.md) has the list for owners.

## Stage 4: hardware checks

Passed on the house (#28, #36):
- Receiver identity (model, serial and firmware read; receiver claimed).
- Web Setup reads from the controller (the on-screen display status fills).
- Volume on-screen display position, and per input "Source's own" (no
  receiver bar on the Apple TV input, bar back on Xbox).
- Info on-screen display Off.
- Room power on and off.
- Input switching from Navigator, Apple TV and Xbox, after build 45's
  capability fix and a controller reboot (#36).

Still to test, **not yet confirmed on hardware**:
- Volume up and down (no bar on Apple TV).
- Mute.
- Tuner.
- Zone 2.
- Ambient-light follow (C11, C12).

Parked until the owner is next at the receiver. Hardware tests change volume,
input and power, so they run only when the room is free.

## Open issues

Open pull request: #42 (audio inputs offer no HDMI, #41), pending.

- [#43](https://github.com/corytron/c4-denon-driver/issues/43) repository,
  documents and dealer manual to the sister projects' standard (this work).
- [#39](https://github.com/corytron/c4-denon-driver/issues/39) round 9 trace:
  a duplicate input change, mute query unanswered, a Web Setup HTTP 500 shown
  as a status.
- [#38](https://github.com/corytron/c4-denon-driver/issues/38) icons: a
  low-poly receiver in Composer, Navigators and Halo (in progress).
- [#35](https://github.com/corytron/c4-denon-driver/issues/35) auto-bind the
  internal tuner, HEOS and Bluetooth audio links.
- [#31](https://github.com/corytron/c4-denon-driver/issues/31) on-screen
  display follow-ups from the #30 review (minors and nits).
- [#23](https://github.com/corytron/c4-denon-driver/issues/23) stage 3 review:
  minor findings.
- [#17](https://github.com/corytron/c4-denon-driver/issues/17) refresh and
  enforce on a Max Volume change; decide the second HDMI output before 1.0.
- [#14](https://github.com/corytron/c4-denon-driver/issues/14) re-read the
  receiver after a silence that swallowed connect-read answers.
- [#11](https://github.com/corytron/c4-denon-driver/issues/11) session layer
  hardening.
- [#3](https://github.com/corytron/c4-denon-driver/issues/3) read-only probe
  of the receiver's interfaces (the first probe is in
  [`research/probe-2026-12-08.md`](research/probe-2026-12-08.md)).

A fix for the on-screen display read-back (the receiver answers with the old
value for up to about 10 s after a write; the check now waits 15 s) is merged
(PR #32) and runs on the house. The remaining on-screen display follow-ups are
in #31.

## Next steps

1. Merge #42 and the standards work (#43), then the icons (#38).
2. Finish the stage 4 hardware checks above.
3. Fix #39 and the open driver issues that touch the cut-over.
4. Save the Composer project, then cut the first prerelease
   (`vX.Y-beta.N`), then a release.
