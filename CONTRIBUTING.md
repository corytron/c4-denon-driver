# Contributing

RealAVR is a personal project: a Control4 DriverWorks driver for the Denon
AVR-X2600H, built for one home and public under the Apache License 2.0. Issues,
discussions and pull requests are welcome; there is no roadmap, and a request
may stay open for a while. Please read the [code of conduct](CODE_OF_CONDUCT.md).

Not affiliated with, endorsed by or supported by Denon, Sound United, D&M
Holdings or Snap One. Denon is a trademark of Sound United, LLC; Control4 is a
trademark of Snap One, LLC. "Denon" only names the receiver; the driver's brand
is RealAVR.

A security problem is not an issue: see [SECURITY.md](SECURITY.md).

## The clean-room rule

RealAVR is written without Denon's own Control4 driver as a source. **Never
submit code, text or data taken from Denon's Control4 driver**: not a
function, not a command table, not a property name or a comment copied or
closely paraphrased from it, and not something reconstructed after reading it.
Say in the pull request where each fact about the receiver came from (the
receiver's own behaviour as you tested it, a probe, the repository's
`docs/research/`). The same goes for Snap One's SDK repositories and
documentation and for any other vendor's driver: nothing is copied from them.
A pull request that breaks this rule is closed.

## Private data

The repository is public. Never put a real LAN address, serial number, MAC
address, room, project or Control4 device name, key, or screenshot of a real
project in a commit, an issue, a log or a pull request. Use the placeholders:

| What | Placeholder |
|---|---|
| Receiver address | `10.0.2.170` |
| Controller address | `10.0.2.10` |
| Receiver serial number | `DNTEST0000001` |
| Rooms | "Room A", "Room B" |

## Setup

You need Lua 5.1, `luacheck`, `busted`, `ruff` and Control4's driver packager
(CI shows the exact install). Then:

- `tools/check.sh`: every check CI runs (luacheck, busted, ruff, build). Run it
  before every commit.
- `tools/build.sh`: builds `build/realavr_x2600h.c4z`.

The driver is Lua 5.1 on the controller's sandbox: documented DriverWorks APIs
only, no C modules, no `require` of anything the package does not carry. The
layout is in `CLAUDE.md`; the design is in `docs/design.md`.

## The GitHub flow

1. **Issue first.** Find or open an issue (labels from `.github/labels.json`).
   For anything that makes the driver act on its own (changing the receiver's
   settings, following addresses, switching zones), agree the behaviour in the
   issue and write it into a contract under `docs/` before any code.
2. **Branch** from `main` with the issue number in the name, such as
   `fix/volume-step-123`. Never push to `main`; it takes pull requests only,
   and the CI check must pass.
3. **Pull request** early, with `Closes #N` in its description and the
   template's checklist filled in. A change of behaviour comes with a busted
   spec.
4. **Changelog.** A change to what the driver does or what its documentation
   says adds a line under `## Unreleased` in `CHANGELOG.md`, written for owners
   and dealers, with the issue number.
5. **Manual and status.** Update the Documentation tab
   (`src/realavr_x2600h/www/documentation.html`) and `docs/status.md` when what
   they say changes. A new Markdown document is linked from `docs/README.md`
   (and from the README if visitors would want it).

Commit in small, working steps with clear messages.

## Testing on hardware

Say what you ran it on (controller OS, Composer Pro version, receiver
firmware) or say it was not run on a controller. The receiver allows one
telnet client, so disconnect any other driver from it first. Always update the
driver in place in Composer Pro; deleting and re-adding it loses its bindings.

Releases follow [docs/release-checklist.md](docs/release-checklist.md).
