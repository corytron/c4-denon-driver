# Design notes

- [`status.md`](status.md): current state and open issues.
- [`design.md`](design.md): the v1 contract.
- [`edge-cases-receiver.md`](edge-cases-receiver.md), [`edge-cases-control4.md`](edge-cases-control4.md): lifecycle corner cases on both sides.
- [`session-design.md`](session-design.md): the session layer contract (queue, link, parser, state, connect read).
- Stage contracts: [`stage2-design.md`](stage2-design.md) (receiver proxy), [`stage3-design.md`](stage3-design.md) (surround, tone, tuner, Programming), [`stage3b-design.md`](stage3b-design.md) (SDDP binding and receiver identity), [`ambient-panel-design.md`](ambient-panel-design.md) (front panel follows the room's light), [`osd-design.md`](osd-design.md) (on-screen displays through the Web Setup).
- [`avrsim-model.md`](avrsim-model.md): the GPU Monte Carlo of the session (D12).
- [`c4-av-guidelines.md`](c4-av-guidelines.md): the Control4 AV guidelines checklist.
- [`icons-design.md`](icons-design.md): the icons in Composer, on Navigators and on Halo, and their GPU renderer (#38).
- Research:
  - [`research/differential.md`](research/differential.md): the stock driver vs. the receiver's interfaces.
  - [`research/behaviour-spec.md`](research/behaviour-spec.md): what the stock driver does, in our words (clean room).
  - [`research/probe-2026-12-08.md`](research/probe-2026-12-08.md): read-only probe of the owner's receiver (web and HEOS).
  - [`research/websetup-inventory-2026-12-09.md`](research/websetup-inventory-2026-12-09.md): every setting the receiver's Web Setup (HTTPS 10443) reads and writes.
  - [`research/denon-protocol-inventory.md`](research/denon-protocol-inventory.md): the receiver's telnet, HTTP and HEOS command sets.
