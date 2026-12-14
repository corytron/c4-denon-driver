# The docs folder

What each file here is for, and whether it describes the driver as it is now
or is a dated record. Every Markdown and JSON file of `docs/`,
`docs/research/` and `docs/reviews/` is listed once.

One rule runs through all of them: [`status.md`](status.md) is the single
page of the present. Every other note keeps its history as written; where a
note and `status.md` disagree about the present, `status.md` and the code
win.

The dealer manual is not here but in the driver, as its Documentation tab in
Composer:
[`src/realavr_x2600h/www/documentation.html`](../src/realavr_x2600h/www/documentation.html).
What each release changes is in [`CHANGELOG.md`](../CHANGELOG.md); the working
rules of the AI sessions that build the driver are in
[`CLAUDE.md`](../CLAUDE.md). Contracts, research and reviews are listed here
and not on the front page of [`README.md`](../README.md).

Labels used below: **current** = kept true for the driver as it is;
**contract** = the specification a piece was built against; **review** = a
dated read of a change, with its findings; **research** = a dated note that
stays as written.

## Start here

- [`status.md`](status.md) (current): what runs on the house, which hardware
  checks passed or are open, open issues and next steps.
- [`design.md`](design.md) (contract): the v1 contract, with its numbered
  decisions (D1 onward).
- [`repo-standard-design.md`](repo-standard-design.md) (contract, #43): what
  the repository, its documents and the dealer manual must be, and who writes
  which file.
- [`release-checklist.md`](release-checklist.md) (current): how a release or
  prerelease is cut: tags, the changelog, the codename blurb, the build and
  the notes.

## Contracts

- [`session-design.md`](session-design.md): stage 1, the session layer (queue,
  link, parser, state, connect read).
- [`stage2-design.md`](stage2-design.md): stage 2, the receiver proxy, power,
  volume and inputs.
- [`stage3-design.md`](stage3-design.md): stage 3, surround, tone, tuner and
  the Programming surface.
- [`stage3b-design.md`](stage3b-design.md): stage 3b, SDDP binding and receiver
  identity.
- [`surround-design.md`](surround-design.md): the surround modes: what the
  Navigator list holds, what is programmable, Movie, Music and Game as
  category recalls, and the speaker layout that holds modes back (#57).
- [`parity-fixes-design.md`](parity-fixes-design.md): the stock-parity
  settings: where RealAVR is made to match Denon's own driver (#49-#56).
- [`ambient-panel-design.md`](ambient-panel-design.md): the front panel
  follows the room's light (#25).
- [`osd-design.md`](osd-design.md): on-screen displays through the Web Setup
  (#28).
- [`avrsim-model.md`](avrsim-model.md): the GPU Monte Carlo of the session
  layer.
- [`icons-design.md`](icons-design.md): the icons in Composer, on Navigators
  and on Halo, and their GPU renderer (#38).
- [`frozen-surface.json`](frozen-surface.json): the driver's Programming
  surface as a frozen snapshot, checked by the tooling so it cannot change by
  accident.

## Checklists and edge cases

- [`c4-av-guidelines.md`](c4-av-guidelines.md): the Control4 AV guidelines,
  with where RealAVR stands on each.
- [`edge-cases-receiver.md`](edge-cases-receiver.md): lifecycle corner cases on
  the receiver's side.
- [`edge-cases-control4.md`](edge-cases-control4.md): lifecycle corner cases on
  Control4's side.

## Research

- [`research/denon-protocol-inventory.md`](research/denon-protocol-inventory.md):
  the receiver's telnet, HTTP and HEOS command sets.
- [`research/differential.md`](research/differential.md): the stock driver
  against the receiver's interfaces (gaps and defects).
- [`research/probe-2026-12-08.md`](research/probe-2026-12-08.md): a read-only
  probe of the author's receiver.
- [`research/websetup-inventory-2026-12-09.md`](research/websetup-inventory-2026-12-09.md):
  every setting the receiver's Web Setup reads and writes.
- [`research/surround-modes-2026-12-13.md`](research/surround-modes-2026-12-13.md):
  which surround modes the X2600H can select, from the receiver's manual and
  protocol sheets and a read-only probe (#57).
- [`research/behaviour-spec.md`](research/behaviour-spec.md): what the stock
  driver does, in our own words (clean-room input to the contract).
- [`research/stock-parity-audit.md`](research/stock-parity-audit.md): every place
  RealAVR differs from the stock driver, classed, with the issues and the
  missing "Compared with the stock Denon driver" sentences (2026-12-13).

## Reviews

- [`reviews/stage3-review.md`](reviews/stage3-review.md): stage 3 (#20).
- [`reviews/stage3b-review.md`](reviews/stage3b-review.md): stage 3b (#24).
- [`reviews/ambient-panel-review.md`](reviews/ambient-panel-review.md): the
  ambient panel (#26).
- [`reviews/osd-review.md`](reviews/osd-review.md): on-screen displays, with
  the TLS mitigations (#28).
- [`reviews/surround-review.md`](reviews/surround-review.md): the surround
  modes (#57).
- [`reviews/parity-review.md`](reviews/parity-review.md): the stock-parity
  fixes (#49-#56).
