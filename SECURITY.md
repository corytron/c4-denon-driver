# Security policy

RealAVR is a Control4 DriverWorks driver for the Denon AVR-X2600H, kept by one
person for one home and public under the Apache License 2.0. Not affiliated
with, endorsed by or supported by Denon, Sound United, D&M Holdings or Snap One.
Denon is a trademark of Sound United, LLC; Control4 is a trademark of Snap One,
LLC.

## Supported versions

Only the latest release on the
[Releases page](https://github.com/corytron/c4-denon-driver/releases) gets
fixes. A prerelease (`vX.Y-beta.N`) is supported until the release that follows
it. Older builds are not patched: update the driver in place in Composer Pro.

## Reporting a vulnerability

Please do not open a public issue for anything security-sensitive. Use
GitHub's private vulnerability reporting on this repository (**Security >
Report a vulnerability**, or
<https://github.com/corytron/c4-denon-driver/security/advisories/new>). If
that is not available to you, contact the author privately through his GitHub
profile, [@corytron](https://github.com/corytron), instead of posting details
anywhere public.

Include the build number (the Driver Version property), the Control4 OS
version, the receiver's model and firmware, what you found and how to
reproduce it. Replace your LAN addresses and serial numbers with the
placeholders [CONTRIBUTING.md](CONTRIBUTING.md) lists.

## Scope

In scope:

- **The driver's code and packages** (`src/`, the `.c4z` files attached to a
  release): anything that lets a network peer, a crafted receiver answer or a
  crafted Control4 command make the driver misbehave beyond what its
  properties and actions allow.
- **Its telnet use.** The driver is the only telnet client the receiver
  allows on TCP port 23, and the receiver's telnet carries no login and no
  encryption. What the driver sends and how it parses what comes back
  (injection through a receiver name or a text field, runaway buffers,
  command floods) is in scope.
- **Its Web Setup use.** Some settings are read and written through the
  receiver's own setup page on HTTPS port 10443. How the driver talks to it,
  what it accepts back and what it logs is in scope.
- **The build and the repository**: the build script, the GitHub workflow, the
  pinned actions, and anything that leaks private data or secrets.

Out of scope:

- The receiver's own firmware, and the lack of authentication on its telnet
  port. They are Denon's; the network's protection of the receiver is the
  home network's job (keep it on a trusted VLAN).
- Control4's controller, Composer Pro and the DriverWorks runtime.

## What to expect

A reply within about a week, a fix or a written decision after that, and
credit in the release notes if you want it. This is a volunteer project: no
bounty, no fixed deadline, no legal threats please.
