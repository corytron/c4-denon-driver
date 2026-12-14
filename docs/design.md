# v1 contract

Status: **contract**, 2026-12-08, issue #2, branch `design/v1-contract-2`. RealAVR for Denon AVR-X2600H, a clean-room replacement for Denon's Control4 driver (owner, 2026-12-08). Every builder reads this page, the documents it cites by section, and nothing of Denon's driver.

Sources:
- [`research/behaviour-spec.md`](research/behaviour-spec.md): B/C/P/I/V/S/T/X rows, what the stock driver does.
- [`research/differential.md`](research/differential.md): G1-G20 gaps, D1-D10 defects.
- [`research/denon-protocol-inventory.md`](research/denon-protocol-inventory.md): "INV §n", the receiver's command set.
- [`edge-cases-receiver.md`](edge-cases-receiver.md): R1-R43.
- [`edge-cases-control4.md`](edge-cases-control4.md): K1-K44, checks C1-C9.
- [`c4-av-guidelines.md`](c4-av-guidelines.md): the guideline checklist.

## Decision index

| # | Decision | Status |
|---|---|---|
| D1 | Proxies and package | decided |
| D2 | Transport and discovery | decided |
| D3 | State only from the receiver | decided |
| D4 | Volume mapping and slider | decided (owner) |
| D5 | Command queue | decided |
| D6 | Liveness and reconnect | decided |
| D7 | Programming surface | decided, trimmed in §7 |
| D8 | Never-send list | decided |
| D9 | Network control in standby | decided |
| D10 | Minimum OS 3.3.0 | decided |
| D11 | Migration from Denon's driver | decided |
| D12 | Simulation, GPU-first | decided (owner) |
| D13 | Receiver-follows power | decided |
| D14 | Volume above the cap on a receiver recall | decided |
| D15 | Receiver identity and model | decided |
| D16 | Capability probe at every connect | decided |
| D17 | Unaccepted settings | decided |
| D18 | Duplicate instances | decided |
| D19 | Frozen-surface manifest in CI | decided |
| D20 | Surround superset with permanent ids | decided |
| D21 | Connection-id map | decided |
| D22 | Standby when all zones are off | decided |
| D23 | Video through the receiver | decided |
| D24 | Plain ON/OFF | decided |
| D25 | Fixed command lists | decided |
| D26 | Built-in inputs from Navigator (HEOS Music, Bluetooth) | decided (owner) |
| D27 | HEOS CLI | decided: after 1.0 |

## 1. Shape (D1, D10, D18, D19, D21, D23)

- **D1** Package `realavr_x2600h.c4z`, driver name "RealAVR for Denon AVR-X2600H", manufacturer "Denon", creator "corytron (community)".
  - Proxies: `receiver` on binding 5001 (outputs: main zone and Zone 2) and `tuner` on 5002.
  - No `<replaces>` (it would silently delete Denon's device: K5), no `SINGLETON_ID`, no `auto_update` (K6, K13).
  - Two `media_player` proxies, "HEOS Music" on 5003 and "Bluetooth" on 5004 (D26).
- **D10** Minimum OS 3.3.0: `DYNAMIC_LIST` command parameters and `sort_order` need it (K14). Must run on OS 3.x and 4.x (C8 checks the date-versioned Composer).
- **D18** Several instances are allowed (a house may have two receivers). Each instance claims its receiver by the serial read at connect (D15). A second instance on the same receiver is shown by the link as "Refused: another client may hold the receiver" (the receiver takes one client); comparing siblings' serials was dropped, as it needs an undocumented read of another device's property ([stage3b-design.md](stage3b-design.md) §3).
- **D19** `tools/frozen_surface.py` checks the frozen surface (K §8) in CI against `docs/frozen-surface.json`. Before 1.0 the manifest is regenerated freely. From 1.0 a change fails CI unless it only adds.
- **D21** Connection ids are fixed at 1.0, and no count may change afterwards (a reboot each time, K8, K11):
  - 4000 main-zone speaker out and 4001 Zone 2 out (audio)
  - 2000 HDMI monitor out (D23)
  - 1000-series HDMI inputs and 3000-series audio inputs, one per back-panel input of the X2600H, named as on its back panel
  - tuner antennas at 3000-3003 on the tuner binding (C9 settles AM/FM)
  - room connections 7000 (main) and 7001 (Zone 2)
  - the network binding 6001
  - Spare ids are reserved in the manifest. The exact table is written with the driver.xml PR, from the X2600H back panel (manual), and is frozen there.
- **D23** The receiver declares HDMI video. The owner's room sends video through it: its HDMI out feeds a sync box and a projector, read in Composer on 2026-12-08, and the receiver's sources reach it over HDMI. Video pathing therefore runs through it. The driver never powers, selects or routes the downstream devices (K18).

## 2. Talking to the receiver (D2, D5, D6, D8, D16, D17)

- **D2** Sole telnet client on TCP 23 (INV §2: one connection).
  - The receiver's Web Setup (HTTPS 10443) reads and writes setup-menu settings telnet lacks, such as on-screen displays and Network Control ([research/websetup-inventory-2026-12-09.md](research/websetup-inventory-2026-12-09.md)).
  - The address comes from the binding on Composer's Network tab, bound to the receiver's SDDP entry (`Denon:AVR-X2600H`; owner's preference, 2026-12-09). A typed address there is the fallback; there is no separate "IP Address" property. An `OnSDDPDeviceStatus` event reconnects a lost or refused link at once ([stage3b-design.md](stage3b-design.md) §1).
  - HTTP on the receiver's web port (8080, probe 2026-12-08) is only for reads telnet lacks. Its `Get…` queries answered empty in the probe, so v1 relies on telnet alone. HTTP stays an option once a probe with a zone on shows it answering.
- **D5** One queue. Default 100 ms between commands (property "Command Spacing (ms)", 50-500).
  - Wait 1 s after `PWON`/`ZMON`/`Z2ON`.
  - After an input change, pause for property "Input Change Pause (ms)" (default 1000).
  - Repeated volume or level steps for one target coalesce to the latest.
- **D6** The receiver pushes every change (INV §2), so liveness is a heartbeat only.
  - `PW?` after 5 s of silence. The sixth unanswered heartbeat means the link is lost (about 30-35 s), as Denon's driver (#56, PF4; it was 30 s and two heartbeats, 90 s, before).
  - Reconnect every 5 s while down, refused or not, as Denon's driver; an SDDP announcement retries at once.
  - Property "Connection" shows "Connected", "Connecting", "Refused: another client may hold the receiver" or "Lost".
- **D8** Never sent:
  - `SYRST` (listed as system reset);
  - `RC…` IR codes where a discrete command exists;
  - firmware-update (`SSFUP…`) and account-credential commands;
  - undocumented marker commands;
  - any setting write before a dealer or programming action (K1).
- **D16** At every connect the driver reads, in this order:
  - power (`PW?`, `ZM?`, `Z2?`), then `SI?`, `MV?`, `MU?` and `MS?`;
  - the settings families of §7 that answer queries;
  - `CV?` (the speakers that exist, up to `CVEND`) and the volume limit (`MVMAX`, else HTTP), with `VIALL2?` and serial for D15.

  The connect-time dump updates state silently: no events fire from it (K30).
- **D17** A set counts as applied only when the receiver echoes it (INV §2: events within 5 s). With no echo in 5 s, the driver logs a debug line and sets property "Last Refused" to the command's name and the time. There is no retry. Greyed settings (tone in Direct, Dynamic EQ without MultEQ, R26-R30) end here.

## 3. State and feedback (D3, D13, D14)

- **D3** Proxy notifications, variables, events and conditionals come only from receiver events and replies (fixing differential D1 and D2). Optimistic state is allowed for nothing in v1. Settings that answer no query are not offered (§7).
- **D13** The receiver can wake or sleep itself: HEOS, AirPlay, CEC from a source, its front panel, auto standby (R3, R7, R8).
  - Zone power is reported to the proxy as the receiver says. Control4 does not turn a room on because the receiver woke (Control4 is the source of truth for rooms).
  - The only power correction: one retry of our own `ZMON`/`Z2ON` if the receiver reports the zone off within 15 s of that command (behaviour spec P3).
- **D14** Cap: effective maximum = min("Max Volume (dB)" property, the receiver's own limit). The receiver's limit is one of Off, +6, +3, 0, −6, −12, −20, −30, −40 dB (probe). The driver reads it and never changes it. If the receiver itself goes above the cap (a Quick Select or an app), the driver sends the cap value once and logs it. Property "Enforce Max Volume" (default On) can turn that off (R21, R22).

## 4. Volume (D4)

- **Owner, 2026-12-09 (#18): the stock driver's scale.** Proxy level N is `MV` N, so 80 = 0 dB and 98 = +18 dB; a level above 98 sends 98. The effective maximum (D14) still bounds what is sent: a level above it sends the cap, and the room shows where the receiver went. Feedback is the whole-dB `MV` number (a half-dB is dropped), and +18 dB reports as 100, as the stock driver does. Existing programming, scenes and room presets keep their meaning at the cut-over.
- Up/down pulses step by property "Volume Step (dB)": main 0.5/1/2 (default 1), Zone 2 1/2 (default 1). Ramps repeat the step with no acceleration and stop at the cap and at the minimum.
- `throttled_vol_ms_rate` is 250 ms, declared once at 1.0 (frozen, K19).
- Mute: discrete on/off, plus `MUTE_TOGGLE` derived from the known state (K19). The toggle is refused while the state is unknown.
- **Owner, 2026-12-08**: the slider rate is 250 ms, and "Max Volume (dB)" defaults to 0 dB (with the 2026-12-09 scale, levels above 80 then stop at 0 dB). The first answer, 100 % = 0 dB, was replaced on 2026-12-09.

## 5. Power, rooms and zones (D22, D24)

- A zone turns on at `CONNECT_OUTPUT` for its output and off at `DISCONNECT_OUTPUT`, as Control4 rooms expect (behaviour spec P1, K15-K16). Zone off is `ZMOFF`/`Z2OFF`. The driver never sends whole-unit standby while the other zone is on (K17).
- **D22** Property "Standby When All Zones Are Off", default Off: the receiver's auto standby covers it. Action "Receiver Standby".
- **D24** The proxy's plain `ON`/`OFF` are logged and ignored, as in Denon's driver: obeying them could cut the other zone. Discrete "Zone Power" and "Receiver Standby" programming commands replace them, and the Documentation tab says so (K24).
- Zone 2 is supported in full, though the owner's house does not bind it today. If the receiver reports Zone 2 unavailable (amp assign, R20, R33), its commands log and do nothing, and "Zone 2 Available" is False.

## 6. Inputs, surround, tuner (D20, D25, D26)

- **Inputs**: discrete `SI…`/`Z2…` from `SET_INPUT`. Bluetooth and HEOS Music both report as `NET` (R37). The driver tells them apart by its own last selection, and reports "Network" when the selection was made elsewhere (behaviour spec I2). If the receiver comes up on another input after a power-on, the asked input is selected again, once (I4).
- **D20** The surround list is a capability. It ships at 1.0 as the full superset of modes the X2600H can report (INV §7, both families, the Dolby and DTS decoder+upmix names), with permanent ids. Quick Select and tone are not in it. A mode that the current stream does not allow ends at D17. The "Surround Mode" variable shows the receiver's own text, so a name not in the list is still visible.
- **D25** Every command list is a fixed superset written in driver.xml, never built from receiver state (saved programming stores the text, K26, C6). Items the receiver lacks at the moment end at D17.
- **D26** (owner, 2026-12-08) HEOS Music and Bluetooth are one-tap sources in Navigator: a `media_player` proxy for each ships at 1.0 (bindings 5003, 5004, final at 1.0). Selecting one powers the zone and selects the input like any source. Their transport keys and now-playing wait for the HEOS CLI (D27), so v1 declares no transport capabilities it cannot report on (K10, K39).
- **Tuner**: AM/FM band, frequency and preset set and up/down, preset store, with frequency and preset feedback (`TF`, `TP`, `TM`). No HD Radio or DAB (T1).

## 7. Programming surface (D7)

Each row is a discrete command with parameters. Each has a variable, a "… Changes" event and (for lists) a conditional, unless marked. Ranges and command strings are in INV §4-§10.

| Group | Items | Notes |
|---|---|---|
| Power | Zone Power (zone, on/off), Receiver Standby, Sleep Timer (zone, off/10-120 min), Auto Standby (zone, value), ECO Mode | |
| Display/panel | Dimmer, Panel Lock, Remote Lock | the locks have no query: command only, no variable |
| Volume | Set Volume (zone, dB), Mute (zone, on/off/toggle) | proxy covers the slider |
| Quick Select | Recall (zone, 1-4), Store (zone, 1-4) | variable: active Quick Select (`MSQUICK ?`). The receiver declares 4 per zone ([probe](research/probe-2026-12-08.md)). |
| Surround | Set Surround (D20 list), Next/Previous | |
| Tone | Tone Control on/off, Bass (−6…+6 dB), Treble (−6…+6 dB) | main zone only (Zone 2 tone N/A) |
| Levels | Channel Level (channel, −12…+12 dB), Reset Levels, Subwoofer Level, Dialogue Level, LFE | channel list: superset, absent speakers end at D17 |
| Audyssey | MultEQ, Dynamic EQ, Reference Level Offset, Dynamic Volume | no LFC or containment on this model |
| Processing | Loudness Management, Cinema EQ, Dynamic Compression, Neural:X, Restorer, Graphic EQ, Headphone EQ, Audio Delay, Room Size, Speaker Virtualizer, Center Spread | declared by the receiver (probe) |
| Speakers | Front A/B/A+B, Bluetooth Transmitter (on/off, mode) | declared by the receiver (probe). Speaker Preset is not in its list: dropped. |
| Video | HDMI Output, HDMI Audio Out, Video Processing Mode, Picture Mode, Video Select, Audio Input Mode | scaler and aspect after 1.0 |
| Zones | All Zone Stereo, Zone 2 follows main | |
| Tuner | Preset Store, Band | |
| Read-only | Volume Limit, Zone 2 Available, Receiver Model, Firmware | variables + events, via D16 (telnet). Input Signal / Audio Format waits for an HTTP read that works (probe: AppCommand answered empty). |

Trimmed after 1.0: HEOS transport (D27), scaler and aspect, repeat/random (no discrete command on this generation, INV §10).

## 8. Properties (D9, D15)

- Connection (read-only), IP Address (override), Command Spacing (ms), Input Change Pause (ms), Max Volume (dB), Enforce Max Volume, Volume Step (dB) main/Zone 2, Standby When All Zones Are Off, Debug Mode (Off/On, back to Off after 90 min as Denon's driver, #45), Last Refused.
- Read-only rows: Model, Serial, Firmware rows, Zone 2 Available, Driver Version.
- **D9** No telnet command reads or sets "Network Control", so v1 has neither a property nor an action for it; the Documentation tab asks for Always On ([stage3b-design.md](stage3b-design.md) §4). (The owner's receiver has it on, read 2026-12-08.)
- **D15** The serial is read at connect. If it differs from the one stored, the driver shows "Receiver changed" and asks the dealer to confirm with an action. Until then it controls nothing (R38, R42). A model other than the AVR-X2600H gets a warning and keeps working (R39). Built in stage 3b: properties Receiver Identity, Model, Serial Number, Firmware; actions Confirm New Receiver, Refresh State ([stage3b-design.md](stage3b-design.md) §2).
- Actions: Reconnect, Receiver Standby, Turn On Network Control, Confirm New Receiver, Refresh State.

## 9. Migration (D11)

Composer cannot update Denon's driver in place to this one. One Windows-session round, under standing approval:
1. Add RealAVR beside Denon's driver.
2. Disconnect Denon's driver from the network binding first (one telnet client, K2).
3. Rebind the connections, room endpoints and video path to RealAVR.
4. Re-point programming that names Denon's device, listing each script for the owner. Volume levels need no conversion: RealAVR uses the stock driver's scale (D4, #18). List any "set volume to N" above 80 for the owner, since the default Max Volume (0 dB) now stops it at 80.
5. Keep Denon's driver, unbound, until RealAVR passes the acceptance list. Then the owner removes it.

## 10. Simulation (D12)

`avrsim` in `~/projects/gpu-toolkit`, GPU-first (C engine, one trial per CUDA thread, with a torch reference), models the queue, liveness, power and zones, D13 retries, D14 cap, D17 echoes and the event flood of an input change. Every counterexample is replayed against the real Lua, and a CPU fixture runs in CI. Its contract, `docs/avrsim-model.md`, is written with the session-layer PR.

## 11. Control4 guidelines

The checklist and per-item status are in [`c4-av-guidelines.md`](c4-av-guidelines.md). Each row there points to a decision above. Departures in v1: plain ON/OFF ignored (D24, to protect the other zone); no balance (the receiver has none).

## 12. Hardware checks before code that depends on them

From #3 (read-only, owner's room free): R hardware checks 1-8 in [`edge-cases-receiver.md`](edge-cases-receiver.md) (telnet only with Denon's driver disconnected), and C1-C9 in [`edge-cases-control4.md`](edge-cases-control4.md) §9 during the test install.

## 13. Build order

1. Session layer (queue, liveness, parser, D16 probe), with the fake receiver and the `avrsim` contract.
2. Proxies, power, volume, inputs.
3. Surround, tuner, the §7 surface.
4. Test install, then the cut-over (D11).
