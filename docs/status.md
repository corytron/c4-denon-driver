# Status

2026-12-08. **Design.** Nothing released. The house still runs Denon's own driver (1.08).

- Board: GitHub project 7 "Denon AVR driver".
- #1 project start: research done (differential, behaviour spec, protocol inventory); skeleton driver and CI.
- #2 v1 contract: [`design.md`](design.md), with 87 edge cases on both sides; the owner's answers of #4 are in (D4, D26).
- Before any hardware test: the read-only probe of #3. Then a test install beside Denon's driver, with Denon's driver disconnected (one telnet client at a time). Then the cut-over in Composer.
