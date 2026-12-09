# Control4 ⇄ Denon AVR-X2600H driver ("RealAVR for Denon AVR-X2600H")
@~/projects/.c4-shared/CLAUDE.md

Control4 DriverWorks driver for the **Denon AVR-X2600H** receiver. It is a clean-room replacement for Denon's own Control4 driver (1.08, 2021). It keeps everything that driver does, fixes its defects, and adds discrete control, events and conditionals for the receiver functions that driver cannot reach. Free, open source (Apache-2.0, public `corytron/c4-denon-driver`). Brand: **RealAVR**. "Denon" is used only to name the receiver it works with. Ported in process (not tooling) from the Hue project (`~/projects/c4-hue-driver`, the reference for what this file leaves open).

## Rules specific to this repo
- Standing approval: act and report. Ask only for a real design choice or something needing Cory's hands (the receiver's front panel or remote, a look at the on-screen menu, a controller reboot from System Manager, a listening check).
- **Clean room** (Cory, 2026-12-08). Denon's driver (`local/inbox/receiver_Denon_AVR-X2600H_serial_ip.xml`) is D&M Holdings' code. It is read only by the coordinator, only to describe behaviour in our own words in `docs/research/behaviour-spec.md`. Agents that write code or tests never get that file or quotes from it. No table, name, structure, comment or IR code of it is carried over. Receiver command strings come from Denon's public protocol sheets via `docs/research/denon-protocol-inventory.md` (interface facts, cited). The file is never tracked, and is never quoted in an issue, PR or commit.
- **Always consult the stock driver** (Cory, 2026-12-08: "not saying it's always right, but we need to look there every time"). Whenever any reference code is read for a feature (our other drivers, Snap One samples), the coordinator also checks how Denon's driver does it, and every feature contract gets a "Compared with the stock Denon driver" section, in our own words, saying for each difference whether it is kept, adopted or departed from, and why (example: `docs/stage2-design.md` §7). The clean-room rule above still holds.
- **One telnet connection**: the receiver accepts one client on TCP 23. This driver is that client. While Denon's driver is still installed, the two must never both be connected (test installs disconnect one first).
- **Feedback from the receiver, not optimism**: proxy state, variables, events and conditionals are set from what the receiver reports. Never set them from what was sent, except where the contract says a value cannot be read back.
- **Control4 AV guidelines**: every feature contract has a "Control4 guidelines" section; departures only where the receiver cannot, with their reason. Lifecycle research goes in `docs/edge-cases-*.md`.
- **Simulation is GPU-first** (Cory, 2026-12-08): the Monte Carlo model of the driver (session, queue, power, zones, feedback; `avrsim`) is built from the start for the host GPU in `~/projects/gpu-toolkit` (`gpu_toolkit.avrsim`): a scalar C engine, one trial per CUDA thread (OpenMP fallback), with a torch reference for readability, only through `gpu_toolkit.gpu.acquire()`. Every counterexample is replayed against the real Lua under the fake runtime, and a CPU fixture of those timelines runs in CI. The sim follows the driver: a PR that changes the session, queue, power, zone or feedback logic updates the model and fixture in the same PR. VM-side only, never a driver dependency. The pattern is the VIZIO project's tvsim (`~/projects/c4-vizio-e65-e1/docs/tvsim-model.md`).
- **No IR codes (`RC…` extension keys) where a discrete command exists**, and none without a contract line saying why.
- **No listening surprises**: tests that change volume, input or power run only when Cory has said the room is free. Volume tests stay at or below the level found, and every test restores the state it found. Hands-on tests: one ask at a time, about a minute at most.
- Private data (public repo): no LAN addresses, MACs, serial numbers, C4 device ids, room or project names in any tracked file, issue, PR, commit or Discussion. Placeholders below. Private captures live in `local/` (gitignored).
- Composer files on the Windows VM live in `C:\c4-denon\`. Controller OS 3.4.3; target OS 3.x and 4.x.

## Placeholders
Receiver 10.0.2.170, controller 10.0.2.10, VM 192.0.2.7, Windows VM 192.0.2.8, serial `DNTEST0000001`, MAC `00:00:5E:00:53:C1`, C4 ids: driver 9040, receiver proxy 9041, tuner proxy 9042, room 9100; rooms "Room A"/"Room B". Ports in use by sibling projects, never reuse: 8080 to 8084, 8090, 8092 to 8099. Ours: 8085 dev server, 8086 install server, 8087 file receiver.

## Commands
- `tools/check.sh` before every commit (CI's one job: luacheck, busted, ruff, build).
- `tools/avrsim.sh` runs the GPU Monte Carlo of the session (`docs/avrsim-model.md`; engine in `~/projects/gpu-toolkit`); `--parity N` checks it against the real Lua, `--write-fixture` rewrites the CI fixture. Any change to `dn.queue`, `dn.link`, `dn.session`, `dn.parser` or `dn.state` updates the engine, harness and fixture in the same PR.
- `tools/build.sh` → `build/realavr_x2600h.c4z` (`<version>` = git commit count).
- Releases: `gh release create vX.Y --generate-notes` with the `.c4z` attached (prereleases `vX.Y-beta.N`). `CHANGELOG.md` keeps an `## Unreleased` section.
- Board: "Denon AVR driver" (board 7: `gh project item-add 7 --owner corytron --url <issue>`).
- State: `docs/status.md`. Index: `docs/README.md`. Contract `docs/design.md`, research `docs/research/`.

Layout: `src/realavr_x2600h/` (`dn/` modules, `www/`), `tests/` (`spec/`, `helpers/fake_c4.lua`), `tools/`, `docs/`, `local/`.
