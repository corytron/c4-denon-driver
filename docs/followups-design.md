# Follow-ups after stock parity: the contract (#61, #39, #11, #14, #17, #23, #31)

The open review findings and hardening issues, fixed in one pass. Denon's
driver is the highest source of truth (owner, 2026-12-13): where a fix
touches behaviour Denon's driver has, match it. The facts about that are in
`docs/research/stock-parity-audit.md`.

## Decisions

| # | Issue | Decision |
|---|---|---|
| FU1 | #11.1 | The queue's wait never exceeds max(spacing, power pause, input pause, any `pause_ms`) after the last write, even if the wall clock steps backwards. Measure with the clock but clamp it, or arm a timer. |
| FU2 | #11.3, #61 m4 | The heartbeat `PW?` goes through the queue as a background query, so it respects spacing and the power pause. `unanswered` counts heartbeats actually **written**, not pushed, so a long Power On Pause cannot drop the link. |
| FU3 | #14 | After a silence that swallowed answers of the connect read (a line arrives after at least one unanswered heartbeat during or after the read), re-read once. One re-read per silence, never a loop. |
| FU4 | #39.2 | GET_IS_MUTED on 5001 (and on the Zone 2 output): answer by sending that output's current mute notification again, from the receiver's reported state. If the mute state is unknown, send nothing. The DriverWorks docs do not describe GET_IS_MUTED, so this is a safe answer, not a documented one. |
| FU5 | #17 (avrsim round 5) | When the D13 retry turns a zone back on, the last level asked is sent again after it, under three bounds the simulation required (B7): only a level the user asked for (a set or a tap, never a ramp step or the enforced cap), never later than HOLD_MS after that ask, and not when the receiver already reports that level. A held level released after the retry is as old as the first held ask. |
| FU6 | #61 m1 | The MN* cursor keys and NS9* transport keys are coalesced per key (a queue key per command). A held key never builds a backlog, and nothing goes out after the queue drains. |
| FU7 | #61 m2 | The proxy power word and the tuner's follow use `unit.power` first: unit standby means OFF, whatever the stale `main.power` says. A PWON whose main zone is reported off does not send ON. |
| FU8 | #61 m3 | When Command Spacing is longer than the ramp rate, a ramp tick never pushes a new level while the last one is still queued (the volume key coalesces). STOP drops any level still queued for that ramp. |
| FU9 | #39.3, #31 | Web Setup: an HTTP 5xx or a timeout is transient. Retry once after 2 s, quietly, and keep the last good status; show the error only when no good status was ever read. The 16 KB cap is enforced while chunks arrive (`OnBodyChunk`, if the DriverWorks URL API documents it; check `~/c4-tools/reference`), not after buffering. m6: the On-Screen Display status says when Media Player has no effect because Volume OSD is "Leave as set". |
| FU10 | #23 | Each of these:<br>- PV and SD report lines that are not a mode leave Picture Mode and Audio Input Mode alone.<br>- TUNER_FREQUENCY is not notified between a band line and its frequency line.<br>- programming `on_probe_done` does nothing for a stopped session.<br>- LIST conditionals handle EQUAL and NOT_EQUAL and refuse other logic.<br>- A bass or treble level is rounded to the receiver's step before it is sent.<br>- A receiver in standby at connect that powers on does not cause a burst of Changed events (one notification per variable). |
| FU11 | #17.2 | The receiver's second HDMI output mirrors the first, so it is **never** modelled. Recorded in `docs/stage2-design.md` (coordinator). |
| FU13 | (found by avrsim A3) | The after-ON read (PF9) skips a query the power-on re-read already has queued, so the queue never holds both. |
| FU12 | #35 | The internal tuner, HEOS and Bluetooth links auto-bind (`idautobind`; coordinator, driver.xml). |

## Ownership (one writer per file; the work is in the worktree `~/projects/c4-denon-driver/local/wt-followups`)

| Owner | Decisions | Files |
|---|---|---|
| A, session | FU1-FU3 | `dn/queue.lua`, `dn/session.lua`, `dn/link.lua` and their specs; `tests/helpers/avrsim_harness.lua`; gpu-toolkit `gpu_toolkit/avrsim_engine.c` and `avrsim.py`; `tests/fixtures/avrsim_cases.lua` (regenerated, parity 200 = 0 mismatches). A also mirrors B's FU5-FU8 in the sim once B is done; the coordinator sends that message. |
| B, proxy | FU4-FU8 | `dn/avproxy.lua`, `dn/volume.lua`, `dn/tuner.lua` (FU7 only), and their specs |
| C, web and programming | FU9, FU10 | `dn/websetup.lua`, `dn/osd.lua`, `dn/speakers.lua` (only to share FU9's retry), `dn/programming.lua`, `dn/parser.lua`, `dn/sound.lua`, `dn/state.lua`, and their specs |
| Coordinator | FU11, FU12; integration | `driver.xml`, `driver.lua`, docs, the manual, `CHANGELOG.md` |

FU10's "TUNER_FREQUENCY" belongs to `dn/tuner.lua`, which is B's file. C
writes the exact change it needs in its report instead.

## Rules for agents

- **Work only in the worktree path above.** The main checkout is in use.
- **Clean room:** never open anything under `local/` other than your
  worktree's own tree (the worktree lives under `local/`, which is fine),
  never `~/projects/c4-denon-driver/local/inbox` or `local/tmp`, and never
  `docs/research/behaviour-spec.md`.
- Lua 5.1, tabs, lines under 120, `.luacheckrc`, busted with the fakes in
  `tests/helpers/`.
- Every decision gets a spec that fails without the change.
- No git.
- **Done:** `busted tests` passes, apart from failures you list as caused
  by another owner, and `luacheck src tests` is clean.
- Report in ≤1.5k characters.

## Compared with the stock Denon driver

- FU2's heartbeat cadence stays as PF4 (Denon's).
- FU4 has no counterpart: Denon's driver ignores GET_IS_MUTED.
- FU6 departs slightly: Denon's driver sends every key press, while
  RealAVR coalesces a held key so a lost release cannot keep the cursor
  moving.

## Control4 guidelines

- Every notification is driven by the receiver's reported state (FU4, FU7).
- Nothing here changes `<capabilities>` except FU12's auto-bind, which needs
  the controller reboot that the next build needs anyway.
