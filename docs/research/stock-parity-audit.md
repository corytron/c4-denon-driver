# Stock-parity audit: RealAVR against Denon's driver

Status: research, 2026-12-13, audit of build 52 plus PR #48 (`origin/main` 905a2f3). Coordinator-level, read-only. Written in this project's own words from reading Denon's Control4 driver for the AVR-X2600H (version 1.08, 2021) once through, end to end: its declarations, properties, queue and timers, connection handling, every proxy command it handles, every response it parses and every property it reacts to. It quotes no code, strings, identifiers, comments, table layouts or remote-key codes from it. Receiver command names are from Denon's public sheets ([`denon-protocol-inventory.md`](denon-protocol-inventory.md)); element, capability, notification and command names of Control4 come from the DriverWorks documentation. Plain numbers (4 s, 250 ms) are facts about behaviour.

**Why.** Cory, 2026-12-13: Denon's driver is the highest source of truth, and he does not want to play whack-a-mole for every place it was not trusted. Two classes of bug had reached hardware: missing declarations (#33 connections, #36 `has_discrete_input_select`) and timing taken from the wrong source (#47, 1 s from the public sheet against the stock 4 s). This audit looks for the rest of both classes in one pass.

**Classes.**
- **(a)** RealAVR should match: a defect. Each has an issue (§4).
- **(b)** RealAVR deliberately departs. It stays only where a contract or review justifies it. Where the contract has no "Compared with the stock Denon driver" sentence yet, §5 gives it.
- **(c)** RealAVR adds something the stock driver lacks.
- **=** no difference (listed so the audit shows what was checked).

## 1. Summary

- Rows: 68. **(a) 22**, **(b) 27**, **(c) 8**, same **11**.
- Eight issues cover the (a) rows: #49 to #56. Two existing issues get a comment (#39, #45).
- The two classes again, now fully walked:
  - **Declarations (#49):** the stock driver declares an always-on power-management method, a power delay of 7, a power command delay of 0 and that a power command is needed, plus RF sections for the tuner. RealAVR declares none of them. This is the largest unknown: the DriverWorks pages describe none of those four elements, so the effect on room turn-on is not known, only that Denon's driver (certified) makes the declarations.
  - **Timing (#50, #51, #52, #56):** command spacing (100 ms against 250 ms), the 2 s FM and 1.25 s AM pause after a tuner band change (none, so the frequency sent 100 ms later can be lost, like #47), ramp acceleration and the main-zone step default (RealAVR ramps twice as fast as stock in the normal listening range), and dead-link detection (90 s against about 30 s).
- Not a defect, and easy to get wrong: Denon's driver re-reads volume and mute after a volume set, a ramp stop and a mute toggle, but the routine it calls is not defined, so that path never runs (§3). Do not build it.

## 2. The comparison

| # | Area | Denon's driver | RealAVR | Class | Severity | Action |
|---|---|---|---|---|---|---|
| D1 | Declarations: power management | Declares an always-on power method, a power delay of 7, a power command delay of 0 and that a power command is needed. | Declares none of the four; Director's defaults apply. | a | High (unverified; the class of #33, #36) | #49: add them with the stock values; hardware-check a room-on from standby. The DriverWorks pages describe none of the four elements, so the effect is assumed, not known. |
| D2 | Declarations: RF | Declares FM and AM RF sections for the tuner. | Only the RF_FM and RF_AM classes on the antenna connections. | a | Low | #49 |
| D3 | Declarations: main-zone audio output class | 4000 carries STEREO and SPEAKER. | 4000 carries SPEAKER only (4001 has both). | a | Low | #49 |
| D4 | Declarations: capability flags | Discrete and up/down volume, discrete mute (no toggle), discrete input select, discrete surround, bass and treble (discrete and up/down), no balance, tuner flags, 56 presets, two audio providers. | Same, except `has_toggle_mute_control` is True (derived toggle, D4 and spec V5). | b | None | Contract fix F1 (toggle). |
| D5 | Declarations: extra capabilities | Declares two audio providers and no consumer counts, no `can_switch`, no `throttled_vol_ms_rate`, no `has_channel_up_down`. | Declares them (stage 2, stage 3). | c | None | None. Keep. |
| D6 | Connections: ids of the room, output and video connections | Main zone 4000, Zone 2 4001, HDMI out 2000, room selection 7000 and 7001, TCP 6001. | The same ids. | = | None | None. |
| D7 | Connections: Zone 2 HDMI out, Zones 3 and 4 | Declares a Zone 2 HDMI output (2001) and Zone 3 and 4 (outputs 4002, 2002, 2003, rooms 7002, 7003). | None of these; Zone 2 is audio only. | b | None | Contract fix F2 (the X2600H has no Zone 3 or 4: inventory row 'Zone 3' N/A; Zone 2 HDMI to be confirmed against the manual). |
| D8 | Connections: input ids and the set offered | About 28 inputs including AUX3-7, network services and HD Radio, hidden for this model; ids 3005 and up, 1005 and up; Tuner and HEOS Music and Bluetooth as inputs of the receiver proxy. | 13 back-panel inputs named as on the receiver; ids 1001-1009, 3001-3013; Tuner, HEOS Music, Bluetooth as inputs too. | b | None | Contract fix F3 (B3 DROP; ids change, so the cut-over rebinds, D11). |
| D9 | Connections: tuner antennas | AM 3003, FM 3004 on the tuner proxy. | AM 3020, FM 3021. | b | None | Contract fix F3 (same sentence). |
| D10 | Proxies | receiver, tuner, one Bluetooth media player (5090). | receiver, tuner, HEOS Music and Bluetooth media players (5001-5004). | c | None | D26 (owner). Keep. |
| D11 | Search type and identify text | `Denon:AVR-X2600H`; identify = hold two front-panel buttons for 3 s. | The same type (both XML forms) and the same instruction in our words. | = | None | None. |
| D12 | RS-232 and the port property | Serial and IP; port property fixed at 23. | IP only, port fixed. | b | None | Contract fix F4 (spec B2; D1). |
| D13 | Minimum OS | Certified on 3.2.2; no minimum declared. | 3.3.0 (DYNAMIC_LIST, sort_order). | b | Low | Contract fix F5: dealers on OS 3.2.x cannot install it. |
| T1 | Queue: spacing | 250 ms between commands (50-2500); also waits 250 ms before the first command after idle. | 100 ms (50-500); first command at once. | a | Medium | #50: default 250, range 50-2500. The 100 came from the protocol sheet's minimum (50), not from Denon's driver. |
| T2 | Queue: pause after a zone power-on | 4 s (0-25 s), after the on-command a room's connect sends. | 4000 ms (0-25000), after any queued zone or unit power-on (#47, #48). | = | None | Done (PR #48). Note: RealAVR also holds sets for the zone until it reports on (P11). |
| T3 | Queue: pause after an input change | 1250 ms (50-2500), after every input command, but not after a repeat of the input already selected on that zone. | 1250 ms (0-5000), after every input command including a repeat. | a | Low | Comment on #39: send the repeat without the pause (this also fixes the doubled 1 s there). |
| T4 | Queue: pause after tuning band change | FM 2 s; AM the input pause. | None. | a | Medium | #51 |
| T5 | Liveness: heartbeat | `PW?` every 5 s while idle; any traffic restarts the 5 s. | `PW?` after 30 s of silence, through the queue. | a | Low | #56 (decide with T6) |
| T6 | Liveness: dead link | Dropped on the sixth silent poll: about 30-35 s. | Two unanswered heartbeats: 90 s of silence. design.md D6 says 60 s. | a | Low | #56; fix the number in D6 either way. |
| T7 | Reconnect | Every 5 s, for as long as it is down. | Back-off 5, 10, 20, 40, 60 s; refused goes to 60 s; an SDDP event retries at once. | b | Low | Contract fix F6; cap discussed in #56. |
| T8 | Volume ramp rate | One step per 250 ms, adjustable 50-500 ms; the queue spacing is set to that rate during a ramp. | One step per 250 ms, constant. | a | Low | #52 (add the property). |
| T9 | Volume ramp acceleration | Below MV 40 the step is x4 (main, 0.5 dB) or x3; below 70 it is x2; above, the plain step. | None. | a | Medium | #52 |
| T10 | Volume ramp end | Runs until STOP or the limit. | Also ends after 10 s (a lost STOP must not run to the cap, #15 review). | b | Low | Contract fix F7. |
| T11 | Volume step defaults | Main 0.5 dB (0.5/1/2), Zone 2 1 dB (1/2), Zone 3 1 dB. | Main 1 dB (0.5/1/2), Zone 2 1 dB (1/2). | a | Medium | #52: default 0.5 for main. |
| T12 | Two zones ramping at once | Interleaves the zones' steps a third of a tick apart. | Independent timers, queue spacing keeps them apart. | b | None | Contract fix F7 (one clause). |
| T13 | Timing property change | Applies at once, link stays up. | Restarts the session: reconnect and a full re-read. | a | Low | #50 |
| T14 | Debug Mode auto-off | Off after 90 minutes; four choices (off, print, log, both). | No timer (design.md says 2 h); Off/On. | a | Low | Existing #45: comment added with the stock figure (90 min). |
| T15 | Connect read | Version information on the first good poll; other state through the zone power-on reads and pushes. | About 60 queries at connect, background priority behind commands; silent, then one notification set. | c | None | Keep; at 250 ms spacing it takes about 15 s (see #50). |
| P1 | Zone on and off | Room connects the output: `ZMON`/`Z2ON`, only if the zone is not known on; disconnect sends the off command. | The same, for audio outputs. | = | None | None. |
| P2 | Read after a zone power-on | Asks the zone's power, input, volume and mute (Zone 2: power and mute) after the on-command. | Nothing; the full read repeats only when the unit's `PW` changes. | a | Low | #53 (behaviour spec P2 says KEEP). |
| P3 | Power-on retry | Once, when the zone is reported off after the on-command and the receiver has just come out of standby; the input is then selected again if it came up on another. | Once, when the zone is reported off within 15 s of our on-command (D13); the input is selected again once (I4). | b | None | Contract fix F8 (gating and the 15 s bound). |
| P4 | Whole-unit power to the receiver proxy | `PW` standby sends OFF, on sends ON. | ON/OFF only from the main zone's `ZM`; `PW` is not forwarded. | a | Medium | #53 |
| P5 | Tuner proxy ON/OFF | ON when the receiver's input becomes the tuner, OFF when it leaves or the main zone goes off. | Never sent. | a | Low | #51 |
| P6 | Disconnect of a video output | Any output id turns its zone off. | Only audio outputs 4000/4001 do; a video path torn down alone does not. | b | Medium (until hardware shows what Director sends) | Written in stage2-design §7; contract fix F9 (design.md §5) and a Watch-then-Listen hardware check. |
| P7 | Last zone off | Sets a flag; no standby. | Default the same; optional 'Standby When All Zones Are Off' (D22). | c | None | Keep. |
| P8 | Plain ON and OFF | Ignored. | Ignored (D24). | = | None | None. |
| P9 | Network control in standby | Sets it itself on the first good poll (default always on) through an undocumented command. | No telnet command on the sheet; the dealer sets it (manual asks for Always On); the 'Turn On Network Control' action is not built (#45). | b | Low for this house (it is on); medium for dealers | Contract fix F10; read it through Web Setup at connect and warn (comment on #45). |
| P10 | Power actions | A choice list that runs one of: connect, disconnect, power on (zone on and a network-playback stop), standby, version info, restart. | 'Receiver Standby', 'Reconnect', 'Refresh State', 'Confirm New Receiver'; Programming has Zone Power. | b | None | Contract fix F11 (spec C4; never sends a restart, D8). |
| P11 | Sets while a zone is off | Queued at once; the 4 s pause is the wait. | Held up to 15 s until the zone reports on, then sent (input, level, mute; newest of each). | c | None | Keep; hardware trace of #47 confirms the wake case. Risk: stale 'off' state holds a set for 15 s (avrsim covers it). |
| I1 | Input select | Discrete from SET_INPUT; resent when the same input is asked again. | The same. | = | None | None. |
| I2 | Input feedback to the proxy | From each input report: audio notification, then video; Zone 2 video as well. | Audio, then video (main); Zone 2 audio only. | b | None | Contract fix F2 (Zone 2 video). |
| I3 | Bluetooth and HEOS (both report as `NET`) | Told apart by what it last selected. | The same (`inputs.resolve`). | = | None | None. |
| I4 | Input codes outside the offered set | Mapped to its (hidden) connection ids. | No notification; the proxy keeps the last input. | b | None | Contract fix F3 (same sentence as D8). |
| V1 | Volume scale | Level N is `MV` N, over 98 sends 98, 98 reports 100, half dB dropped. | The same (#18), bounded by the cap. | = | None | None. |
| V2 | Volume 99 | A reported 99 reads as level 0. | Reads as 100 (clamped). | a | Low | #52: check the trace; fix if 99 ever arrives. |
| V3 | Volume cap | None. | Max Volume (default 0 dB) bounds sets; 'Enforce Max Volume' resends the cap once per 2 s. | c | None | Owner decision, D4/D14. |
| V4 | Read after a volume set, a ramp stop and a mute toggle | Calls a routine that is not defined, so nothing is read or sent. | None. | = | None | None: not a difference in behaviour (see §3). |
| V5 | Mute | Discrete on/off with feedback; MUTE_TOGGLE is not handled; GET_IS_MUTED is not handled. | Discrete on/off with feedback; MUTE_TOGGLE from the known state; GET_IS_MUTED not handled. | b | None | Contract fix F1. #39 item 2 is not a parity gap (stock does not answer it either). |
| V6 | Bass and treble | Raw 44-56, tone-on first, no feedback. | The same scale and tone-on step, with feedback. | c | None | stage3-design §7 has it. |
| V7 | Balance | Commands exist, capability says none. | Dropped. | b | None | Spec V7. Contract fix F1. |
| V8 | Volume steps from absolute or relative | Default step: the receiver's own up/down; other steps: absolute from a tracked base. | Always absolute from the last asked-for or reported level. | b | None | Written: stage2-design §7 (D4). |
| S1 | Surround feedback | Reports the asked mode at once, ignores the receiver's reports. | From the receiver's `MS` only. | b | None | Written: stage3-design §7. |
| S2 | Surround list | Modes plus Quick Select 1-5 for three zones plus tone entries; Standard is in the list. | 113 modes; Quick Select and tone are Programming commands; Standard is not an X2600H mode. | b | None | Written: stage3-design §7, §10. Contract fix F12 adds the migration line for programming that used Quick Select ids. |
| S3 | Surround ids | Its own. | The same ids for the shared modes. | = | None | None. |
| U1 | Tuner channel set | Selects the AM or FM band if it differs from the last one set, then `TFAN`. | The same, but without the pause (T4). | = | None | See T4. |
| U2 | Tuner preset recall | Letter A-G plus 1-8 form. | `TPAN01`..`TPAN56` from the sheet. | b | None | Contract fix F13 (stage3-design §7 says 'the same'); hardware check C10. |
| U3 | Tuner keys | START_CH and PULSE_CH are preset up/down, PRESET_UP/DOWN, SKIP_FWD/REV are tune up/down; scan keys are remote-key codes. | PULSE and PRESET only; START_*, SKIP_* ignored; scan ignored. | a | Low | #51 (scan stays out: no discrete command, D8). |
| U4 | INPUT_TOGGLE and REQUEST_CURRENT_MEDIA_INFO on the tuner | Toggle flips AM/FM; the request re-reads the band. | Not handled. | a | Low | #51 |
| U5 | AM minimum channel | 520. | 530. | a | Low | #51 |
| U6 | RDS station name | Read on a timer on regional models. | None. | b | None | Contract fix F14 (spec T2; the US model has no RDS). |
| U7 | HD Radio and DAB | Code present, proxy hidden for this model. | None. | b | None | Spec T1 (DROP). |
| N1 | Receiver menu navigation keys | MENU, RECALL, CANCEL, GUIDE, INFO, ENTER, cursor keys send the receiver's menu commands; digits, star and pound send remote-key codes. | Not handled (logged). | a | Low | #55 |
| M1 | Bluetooth media player keys | PLAY, PAUSE, STOP, SKIP_FWD, SKIP_REV sent as remote-key codes; same for the receiver's network sources. | Ignored on 5003 and 5004 (D26/D27 defer transport to the HEOS CLI). | a | Medium | #54: use the sheet's network transport commands; say so if the receiver ignores them on Bluetooth. |
| R1 | Firmware, version and MAC properties | Read from the version query on the first poll: model, serial, MACs, firmware parts, HEOS parts. | Model, serial, firmware; identity gate. | b | None | Spec C5: contract fix F15 (MACs are not kept; HEOS rows are not read). |
| R2 | Firmware update, streaming-account and marker commands | Present (update check/start, credentials, a Control4 marker). | Absent (D8). | b | None | Spec X3, X4, C6. |
| R3 | Front-panel lock, on-screen-display and update-notification properties | Send a setting when the property changes; the value is not read back. | Panel Lock is a Programming command; OSD is read and written through Web Setup; no update-notification setting. | b | None | Spec X2. |
| R4 | Settings that close the menu first | HDMI, graphic EQ and headphone EQ commands send a menu-off first. | No. | b | None | Contract fix F16 (not needed for the discrete sheet commands; confirm on hardware C-menu). |
| R5 | Additions with no stock counterpart | - | Identity gate, SDDP binding and reconnect, ambient-light panel follow, on-screen-display control, Programming surface (variables, events, conditionals), boot-wait hold, connect read, Max Volume. | c | None | Keep. |

### The command spacing, judged (asked for in the brief)

The spacing is class (a). Denon's driver waits 250 ms before every command, and that value (adjustable 50-2500 ms) has been the field behaviour of a certified driver for years. RealAVR's 100 ms came from the public sheet's 50 ms minimum, the same source that gave the wrong 1 s in #47, and no contract text justifies it against 250. The risk of 100 is a receiver that drops or merges commands while it is busy (booting, processing a HEOS event flood); the cost of 250 is a slower burst (about 15 s for the 60-query connect read, which is background priority, and about 1 s for a room-on's own commands). Fix in #50, with the property range widened to 50-2500 so a dealer can go either way.

## 3. Things that look like differences and are not

- **Re-read after a set.** After a volume set, a volume ramp stop and a mute toggle, Denon's driver tries to queue a volume and a mute read. The routine it calls does not exist in the file, so the call fails after the real work is done and nothing is read. RealAVR's absence of that read is parity.
- **GET_IS_MUTED.** Denon's driver does not handle it either (#39 item 2 is not a parity gap; answer it by the proxy documentation, not by the stock driver).
- **The 4 s power pause** applies in the stock driver only to the power-on command a room's connect sends, and RealAVR's applies to any queued zone or unit power-on. In the field the two are the same sequence.
- **Poll answered by any traffic.** The stock driver restarts its 5 s poll on every non-power message, so its poll is a silence timer, like RealAVR's, just 6 times shorter.

## 4. Issues

| Issue | Rows | What | Severity |
|---|---|---|---|
| [#49](https://github.com/corytron/c4-denon-driver/issues/49) | D1-D3 | power management, RF and STEREO declarations | High (unverified) |
| [#50](https://github.com/corytron/c4-denon-driver/issues/50) | T1, T13 | command spacing 250 ms; timing properties apply live | Medium |
| [#51](https://github.com/corytron/c4-denon-driver/issues/51) | T4, P5, U3-U5 | tuner: band-change pause, ON/OFF, keys, toggle, AM minimum | Medium |
| [#52](https://github.com/corytron/c4-denon-driver/issues/52) | T8, T9, T11, V2 | ramp rate, acceleration, step default, MV 99 | Medium |
| [#53](https://github.com/corytron/c4-denon-driver/issues/53) | P2, P4 | read after a zone power-on; `PW` to the receiver proxy | Medium |
| [#54](https://github.com/corytron/c4-denon-driver/issues/54) | M1 | Bluetooth and HEOS transport keys | Medium |
| [#55](https://github.com/corytron/c4-denon-driver/issues/55) | N1 | menu navigation keys | Low |
| [#56](https://github.com/corytron/c4-denon-driver/issues/56) | T5, T6, T7 | dead-link detection and reconnect cadence | Low |
| [#45](https://github.com/corytron/c4-denon-driver/issues/45) (existing) | T14, P9 | Debug Mode auto-off; network control: comment adds the stock 90 min and the Web Setup read | Low |
| [#39](https://github.com/corytron/c4-denon-driver/issues/39) (existing) | T3 | the repeat of an input should not take the pause: comment | Low |

Each issue says how to verify it on hardware. None needs a ramp or a volume change beyond what the owner allows: they run only when the room is free, volume at or below the level found.

## 5. Contract fixes: the missing "Compared with the stock Denon driver" sentences

Proposed text, to go where named. Written in our own words; each (b) row stands only with its sentence.

- **F1** (design.md D4 and §4, volume and mute). *Compared with the stock Denon driver:* it declares discrete mute only and does nothing on MUTE_TOGGLE, and it has balance commands although its capabilities say there is no balance. RealAVR declares the toggle and derives it from the known mute state (refused while unknown), because Control4's own mute button sends it, and drops balance because the X2600H has none.
- **F2** (design.md D21, §1 connections). *Compared with the stock Denon driver:* it declares a Zone 2 HDMI output and Zones 3 and 4. RealAVR declares Zone 2 as audio only and no Zones 3 or 4: the X2600H's command set has no Zone 3 or 4 (inventory), and Zone 2 has no separate video output (to confirm in the owner's manual before 1.0; adding a connection later is an addition and passes `frozen_surface.py`).
- **F3** (design.md D21 and §6). *Compared with the stock Denon driver:* it offers about 28 input connections, most of them hidden for this model, and the network services (USB, Internet Radio, Favorites, Media Server) and AUX3-7. RealAVR offers the 13 sources and back-panel inputs the X2600H has, under new ids (tuner antennas 3020 and 3021 instead of 3003 and 3004), so the cut-over rebinds (D11). A report of an input outside the set sends no notification and the proxy keeps the last input.
- **F4** (design.md D1/D2). *Compared with the stock Denon driver:* it controls over RS-232 or IP and has a port property. RealAVR is IP only on 23: Denon documents no serial port on the X2600H.
- **F5** (design.md D10). *Compared with the stock Denon driver:* it was certified on OS 3.2.2 and declares no minimum. RealAVR declares 3.3.0 because DYNAMIC_LIST parameters need it; a controller on 3.2.x cannot install RealAVR.
- **F6** (design.md D6). *Compared with the stock Denon driver:* it polls `PW?` every 5 s of silence, declares the link dead after the sixth silent poll (about 30-35 s) and retries every 5 s. RealAVR sends a heartbeat after 30 s of silence, declares it dead after two unanswered heartbeats (90 s in total; the contract said 60) and backs off 5, 10, 20, 40, 60 s, going straight to 60 s when the receiver refuses (another client holds its one connection, R10). The reason is fewer polls and not fighting another client; the cost is slower detection of a silent receiver, partly met by the SDDP reconnect. Revisit with #56.
- **F7** (stage2-design §7, ramps). *Compared with the stock Denon driver:* a ramp runs until STOP or the limit, and two zones ramping at once interleave their steps. RealAVR's ramp also ends after 10 s (a lost STOP must not run the volume to the cap) and its two zones ramp on independent timers that the queue spacing keeps apart.
- **F8** (design.md D13). *Compared with the stock Denon driver:* it retries the power-on once when a zone is reported off after the on-command, and only when the receiver has just come out of standby; it then selects the input again if the receiver came up on another. RealAVR retries once when the zone is reported off within 15 s of its own on-command, whatever the receiver was doing, and reselects once inside the same window.
- **F9** (design.md §5). *Compared with the stock Denon driver:* any DISCONNECT_OUTPUT switches its zone off. RealAVR switches a zone off only for its audio output (4000/4001), because a video path torn down alone (Watch, then Listen) must not silence the room (stage2-design §7). Hardware check: Watch then Listen leaves the zone on.
- **F10** (design.md D9). *Compared with the stock Denon driver:* it turns the receiver's network control in standby on by itself at its first good poll, with an undocumented command. RealAVR uses only the commands on Denon's sheet, which has none, so the dealer sets it (the manual asks for Always On) and the "Turn On Network Control" action (#45) will do it through Web Setup. Without it a receiver in standby cannot be woken by Control4.
- **F11** (design.md §8, actions). *Compared with the stock Denon driver:* it has a "send command" property with connect, disconnect, power on, standby, version info and restart. RealAVR has the actions Reconnect, Receiver Standby, Refresh State and Confirm New Receiver, power on through Programming's Zone Power, and never a restart (D8).
- **F12** (design.md D11 step 4). *Compared with the stock Denon driver:* Quick Select 1-5 for each zone and the tone steps are entries of the surround list. In RealAVR they are Programming commands, so programming that used those surround ids must be re-pointed at the cut-over (list each script).
- **F13** (stage3-design §7, tuner presets). The row says "the same". Only the +1 shift is the same: the stock driver addresses presets as a letter A-G plus a digit 1-8, RealAVR sends `TPAN01`..`TPAN56` from the sheet. C10 confirms the recall on hardware.
- **F14** (stage3-design §3). *Compared with the stock Denon driver:* it reads the station name on a timer on regional models. RealAVR does not: the US X2600H has no RDS (spec T2).
- **F15** (stage3b-design §6). *Compared with the stock Denon driver:* it shows model, serial, both MAC addresses, ten-odd firmware part versions and five HEOS version rows. RealAVR keeps model, serial and one firmware row and stores the serial for the identity gate (D15); MACs are not kept (private) and the HEOS rows are not read.
- **F16** (design.md §7). *Compared with the stock Denon driver:* its HDMI, graphic-EQ and headphone-EQ commands first send a menu-off. RealAVR's are discrete sheet commands and send none; confirm on hardware that a menu left open does not swallow them (R25).

## 6. Behaviour-spec rows, one by one

Result: OK = RealAVR does what the verdict says now; Gap = an issue; Dep = a stated departure (§5).

| Row | Verdict in the spec | RealAVR now | Result |
|---|---|---|---|
| B1 | KEEP receiver and tuner; Bluetooth player keys only | HEOS player added; Bluetooth keys ignored | Gap #54 |
| B2 | IP KEEP; RS-232 DROP | IP only | OK, F4 |
| B3 | KEEP visible set; DROP services | 13 sources | OK, F3 |
| B4 | KEEP outputs | Zone 2 HDMI absent | Dep F2 |
| B5 | FIX list | 113 modes | OK |
| B6 | KEEP capabilities, each checked | all but toggle mute equal | Dep F1 |
| B7 | KEEP identify | same instruction | OK |
| C1 | KEEP connect on binding | yes | OK |
| C2 | KEEP liveness; cadence by contract | 30 s heartbeat, 90 s | Gap #56, F6 |
| C3 | KEEP queue and pauses, defaults kept | 100 ms; 4 s and 1.25 s done; FM 2 s missing | Gap #50, #51 |
| C4 | FIX into actions; never restart | yes | OK, F11 |
| C5 | KEEP model, firmware | yes | OK, F15 |
| C6 | network control visible; marker DROP | not built | Dep F10, #45 |
| C7 | KEEP debug with auto-off | no timer | Gap #45 |
| C8 | DROP | dropped | OK |
| P1 | KEEP | yes; video-only disconnect differs | OK, Dep F9 |
| P2 | KEEP the reads after power-on | none | Gap #53 |
| P3 | KEEP single retry | once, 15 s | OK, F8 |
| P4 | KEEP whole-unit power | main zone only | Gap #53 |
| P5 | KEEP tuner off | never sent | Gap #51 |
| P6 | KEEP actions without the stop | standby action; power on in Programming | OK, F11 |
| I1 | KEEP | yes | OK |
| I2 | KEEP NET quirk | yes | OK |
| I3 | KEEP | audio then video | OK |
| I4 | KEEP re-select | once, 15 s | OK, F8 |
| I5 | KEEP band select, toggle | select yes, toggle no, pause no | Gap #51 |
| V1, V2 | FIX | the stock scale again (#18) | OK |
| V3 | KEEP ramp and steps; curve by contract | no acceleration, default 1 dB | Gap #52 |
| V4 | KEEP mute | yes | OK |
| V5 | FIX toggle | yes | OK, F1 |
| V6 | FIX tone | yes | OK |
| V7 | KEEP no balance | yes | OK, F1 |
| S1, S2 | FIX | yes | OK |
| T1 | KEEP AM/FM parts | channel keys partly | Gap #51 |
| T2 | contract decides | none | Dep F14 |
| X1 | FIX | surface | OK |
| X2 | KEEP as properties, read back | Programming and Web Setup | Dep F10, F16 |
| X3, X4 | DROP | dropped | OK |

## 7. Not covered, and what this audit assumed

- Denon's driver was read as one file and its behaviour judged from reading, not from a live run beside RealAVR. Rows where the receiver decides (what `PW` standby also sends, whether a 99 ever arrives, whether Director sends a video-only disconnect) carry a hardware check in their issue.
- The meaning of the power-management elements (D1) is unknown to us; #49 treats the stock values as correct by the owner's rule, and its verification is the room-on from standby.
- HD Radio, DAB, firmware update and account-credential code of the stock driver were read and not compared: those rows are DROP by the spec and by D8.
- RealAVR's own additions (§2, class c) were not reviewed for correctness here; they have their own contracts and reviews.
