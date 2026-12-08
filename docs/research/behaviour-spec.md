# What the stock driver does: behaviour spec (clean room)

Status: research, 2026-12-08, issue #1. Written by the coordinator, in this project's own words, from reading Denon's Control4 driver for the AVR-X2600H (version 1.08, 2021) and Composer's view of it in the owner's house. **This is the only description of that driver that agents building RealAVR may use.** It describes *what* the driver does as seen from Control4 and from the receiver, never how its code is written. It quotes no code, no identifiers and no comments from it. Receiver command strings are interface facts from Denon's published protocol sheets ([`denon-protocol-inventory.md`](denon-protocol-inventory.md)). Control4 names (proxies, capabilities, proxy commands and notifications) come from the DriverWorks documentation.

Every row ends with a verdict for RealAVR:
- **KEEP**: behave the same way.
- **FIX**: same purpose, corrected behaviour (the reason is given).
- **DROP**: not carried over.
- **NEW**: not in the stock driver (see [`differential.md`](differential.md)).

## 1. Shape in Composer

| # | Behaviour | Verdict |
|---|---|---|
| B1 | One protocol driver with three proxies: a `receiver` (main zone and Zone 2 as two outputs), a `tuner` (AM/FM antennas as its inputs), and a `media_player` named "Bluetooth" with transport keys. | KEEP the receiver and tuner. The Bluetooth media player is decided in the v1 contract: it has no feedback and only key presses. |
| B2 | Control by IP (TCP 23, the address found by SDDP) or by RS-232 (9600 8N1). | KEEP IP with SDDP. RS-232: the X2600H has no serial port that Denon documents, so DROP unless the contract finds one. |
| B3 | Inputs: CD, DVD, Blu-ray, Phono, CBL/SAT, TV Audio, Game, Media Player, AUX1, AUX2, HEOS Music, Bluetooth, Tuner, plus AUX3-7 and old network services (Pandora, SiriusXM, Internet Radio, Media Server, iPod/USB, Favorites, HD Radio) hidden for this model. | KEEP the visible set. DROP the old network services (the X2600H selects them through HEOS). |
| B4 | Outputs: an HDMI video output and a speaker audio output for the main zone, a Zone 2 audio output, and room-selection connections for each. | KEEP |
| B5 | Surround list of 33 entries: 17 sound modes, Quick Select 1-5 for the main zone and Zone 2, and tone-control entries (tone on/off, bass up/down, treble up/down) mixed in as "modes". | FIX: the real sound modes only, the full list for this model (differential G12). Quick Select and tone become their own commands. |
| B6 | Capabilities say: discrete volume, mute, input, surround, bass and treble; no balance; tuner with 56 presets and discrete channel entry. | KEEP, each one checked against what RealAVR really implements. |
| B7 | Its identify text in Composer asks the dealer to hold two front-panel buttons for 3 s. | KEEP the idea (SDDP identify), in our own words. |

## 2. Connection and liveness

| # | Behaviour | Verdict |
|---|---|---|
| C1 | Opens TCP 23 when the network binding is made and keeps it open. | KEEP |
| C2 | Every 5 s it asks for power (`PW?`). After more than 5 polls with no reply it drops the connection. It retries the connection every 5 s while it is down. | KEEP the liveness idea. The cadence is decided in the contract (minimize polling: the receiver pushes changes, so the poll is only a heartbeat). |
| C3 | Sends commands from one queue: 250 ms between commands by default (adjustable 50-2500 ms), a longer pause after a power-on (4 s, 0-25) and after an input change (1250 ms, 50-2500). Tuning to FM waits 2 s. | KEEP the queue and the post-power and post-input pauses, defaults kept. The protocol's own minimum is 50 ms, and 1 s after `PWON`. |
| C4 | A "Send Command" property list: Connect, Disconnect, TurnAVROn, TurnAVROff, GetVersionInfo, Restart AVR. | FIX: these become Actions (buttons), not a property whose value stays stuck on the last choice. "Restart AVR" sends `SYRST`, which the FY21 sheet lists as a *system reset* (the wording reads as a factory reset). DROP it until a safe restart command is verified. Never send `SYRST`. |
| C5 | On the first good poll it reads version information (`VIALL2?`) into read-only properties: model, serial, MACs, firmware part versions, HEOS version/build/module/configuration/locale. | KEEP the model and firmware rows. Serial and MACs are kept, but never logged in debug output that may be shared. |
| C6 | On the first good poll it also turns the receiver's "network control in standby" on, and sends an undocumented marker command telling the receiver that Control4 controls it. | Network control: KEEP, but as a visible property the dealer sets, with a warning that off means no power-on from standby. It is not changed silently. The marker: DROP (undocumented). |
| C7 | A "Debug Mode" with Print, Log or both, which switches itself off after 90 minutes. | KEEP (Off/On, automatic off after a set time). |
| C8 | An action that destroys all its timers. | DROP (a fix for its own timer leaks). |

## 3. Power

| # | Behaviour | Verdict |
|---|---|---|
| P1 | Turns a zone on only when Control4 connects that zone's output (a room selects a source). The proxy's plain ON and OFF are ignored. A zone goes off when the room disconnects it (room off). | KEEP (this is Control4's room model). |
| P2 | After switching a zone on it asks for that zone's power, input, volume and mute. | KEEP |
| P3 | Remembers that a zone was being switched on. If the receiver then reports that zone off (e.g. it was still booting), it switches it on again, once. | KEEP the single retry. |
| P4 | Whole-unit power from the poll: standby sends OFF to the receiver proxy, on sends ON. | KEEP, plus per-zone feedback from `ZM`/`Z2`. |
| P5 | When the main zone goes off and the tuner is not in use, it tells the tuner proxy it is off. | KEEP |
| P6 | The "TurnAVROn" action switches the main zone on and sends a network-playback stop. "TurnAVROff" puts the whole unit in standby. | KEEP as actions, without the stop. |

## 4. Input

| # | Behaviour | Verdict |
|---|---|---|
| I1 | Sets the input of the main zone (`SI…`) or Zone 2 (`Z2…`) from the proxy's SET_INPUT. It remembers the last input it set per zone; asking again for the same input still sends it. | KEEP |
| I2 | Choosing Bluetooth or HEOS Music asks for the input afterwards, because the receiver reports both as the network source (`SINET`). The driver then tells them apart by what it last selected. | KEEP. This is a real receiver quirk: both report as `NET`. |
| I3 | Reports the input to the proxy (audio and video) from the receiver's own `SI` events, including changes from its remote. | KEEP |
| I4 | After a zone is switched on, if the receiver comes up on another input than the one Control4 asked for, it selects the asked input again. | KEEP |
| I5 | Tuner proxy SET_INPUT (AM or FM antenna) selects the tuner band. An input toggle flips AM/FM. | KEEP |

## 5. Volume and mute

| # | Behaviour | Verdict |
|---|---|---|
| V1 | SET_VOLUME_LEVEL sends the proxy's 0-100 level straight as the receiver's 00-98 volume value (1 % = 1 dB, whole dB only, over 98 clamped). | FIX: the contract sets a documented mapping, with a dealer-set maximum and half-dB resolution (differential D4). |
| V2 | Volume feedback: the receiver's value goes back as the level, with 98 shown as 100 and its minimum shown as 0. | FIX with V1. |
| V3 | Volume up/down pulses and ramps (start/stop). The ramp sends a step every 250 ms (adjustable 50-500), with bigger steps at low volume: ×4 (main zone at 0.5 dB) or ×3 below value 40, and ×2 below 70. A step property sets the main zone to 0.5/1/2 and Zone 2 to 1/2. The ramp stops at the top and the bottom. With several zones ramping at once it interleaves their steps. | KEEP the ramp, the step properties and the stop at the ends. The acceleration curve becomes a contract decision. |
| V4 | Mute on/off for each zone, with feedback from the receiver. | KEEP |
| V5 | MUTE_TOGGLE and LOUDNESS commands are not handled (they do nothing). | FIX: toggle from the known state. Loudness maps to the receiver's loudness management or is not declared (differential D5, D6). |
| V6 | Bass and treble: up/down turns tone control on, then steps. "Set" accepts only the receiver's raw 44-56 and ignores anything else. No feedback. | FIX (differential D2, D3). |
| V7 | Balance commands exist but the receiver model has none. The capability says no balance. | KEEP "no balance". DROP the commands. |

## 6. Surround

| # | Behaviour | Verdict |
|---|---|---|
| S1 | Selecting a mode sends it and immediately reports that mode back to the proxy, whatever the receiver does. | FIX: report only what the receiver says (`MS`), including its double report on a change (differential D1). |
| S2 | The receiver's own surround reports are ignored. | FIX (S1). |

## 7. Tuner

| # | Behaviour | Verdict |
|---|---|---|
| T1 | Channel set, tune up/down, preset set/up/down; frequency feedback to the tuner proxy. Handles HD Radio and DAB variants not present on this model. | KEEP the AM/FM parts. DROP HD Radio and DAB. |
| T2 | Asks for the station name on a timer while on the tuner (regional models). | Contract decides (RDS is Europe/Asia only). |

## 8. Settings sent as receiver commands

| # | Behaviour | Verdict |
|---|---|---|
| X1 | A list of 72 parameterless commands in Programming: zone power, ECO, dimmer, video select, HDMI out, HDMI audio, HDMI control, audio input mode, all-zone stereo, picture mode, MultEQ, graphic/headphone EQ, Dynamic EQ/Volume, LFC, restorer, repeat, random, restart. Some send IR remote codes that cycle a setting. | FIX: discrete commands with parameters, grouped, with feedback where the receiver reports it. No IR code where a discrete command exists. No restart (C4). LFC is not on this model. |
| X2 | Properties that send settings once when changed: network control in standby, firmware-update notifications, the now-playing on-screen display, front-panel lock. The receiver's actual value is never read back. | KEEP as properties, read back where the receiver answers. |
| X3 | Firmware check/update properties (check, start, status) exist in the code but are hidden for this model. | DROP (owner rule: no internet reliance; firmware stays with the receiver's own menu). |
| X4 | Sets streaming-service account credentials over telnet (old models). | DROP |

## 9. Not in the stock driver at all

Everything in [`differential.md`](differential.md) §3 (G1-G20) and §4 (D1-D10) that is not answered above. The v1 contract decides which of them ship in 1.0.
