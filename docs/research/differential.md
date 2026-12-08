# Denon AVR-X2600H: installed driver vs. the receiver's control interfaces

Date: 2026-12-08. **Superseded in part (owner, 2026-12-08):** section 5 assumed a companion driver beside Denon's. The project became a clean-room replacement that owns the telnet connection itself ([`behaviour-spec.md`](behaviour-spec.md)), so §5's HTTP-only constraint no longer binds. HTTP stays available for the few reads telnet lacks. Inputs:

- **Installed driver**: `receiver_Denon_AVR-X2600H_serial_ip.c4i`, driver.xml version 108 ("1.08"), D&M Holdings, created 2018-12-14, modified 2021-07-08, Control4-certified 2021-08-02 for OS 3.2.2. Read in the owner's Composer Pro in a read-only round by the Windows session: properties, connections, the full Programming view (commands, combo lists, conditionals, loops, events, variables) and the driver file. The driver is **plain, unencrypted Lua**, so the code was read directly, not guessed at. The raw captures stay in `local/inbox/`: they hold house device ids and are private.
- **Receiver interfaces**: [`denon-protocol-inventory.md`](denon-protocol-inventory.md). This is the telnet set from Denon's FY17 (X2400H) and FY21 (X2700H) protocol sheets, which bracket the X2600H, plus the HTTP AppCommand interface and the HEOS CLI.

Labels: **CODE** means seen in the driver's Lua or driver.xml. **COMPOSER** means seen in the Programming view. **PROTO** means in the protocol inventory, and it inherits that file's V/A label. **HW?** means it still needs a hardware check.

## 1. How the installed driver works

| Fact | Source |
|---|---|
| It holds the receiver's **telnet port 23** permanently (property `IP Port = 23`, `Connected To Network = true`). IP control is bound by SDDP. RS-232 is unbound. | COMPOSER |
| It polls `PW?` every 5 s and reconnects after 5 s. Commands go out through a queue with a 250 ms gap (1250 ms after an input change, 4 s after power on). | CODE |
| It parses only these replies: `ZM`, `PW`, `SI`, `MV`, `MU`, `Z2`/`Z3`/`Z4`, `TF`, `HD`, `AN`, `DA`, `VI`, `SY`, `SS`, `RB`. **`MS` (surround) is matched and then discarded.** `PS*`, `CV*`, `SD`, `VS*`, `DIM`, `ECO`, `SLP`, `STBY` and `TP`/`TM` are ignored. | CODE (`processSerial`) |
| The protocol device declares **no events, no conditionals and no variables** of its own. Everything in Programming comes from the stock receiver, tuner and media_player proxies. | COMPOSER, CODE |
| Its "Device Specific Command" list is 72 entries with **no parameters**. They go through the `LUA_ACTION` path, which sends a fixed string from a table. | COMPOSER, CODE |
| Proxies: receiver (main and Zone 2 outputs), tuner (AM/FM), and media_player "Bluetooth". HEOS Music is only an input. It has no transport and no now-playing. | COMPOSER |

## 2. What works (programming surface the driver does cover)

| Function | How it is exposed | Discrete? | Feedback to C4 |
|---|---|---|---|
| Power main / Zone 2 | proxy On/Off, DSC `MAIN_ZONE_ON/OFF`, `ZONE2_ON/OFF` | yes | yes (`ZM`, `Z2`) |
| Input main / Zone 2 (13 inputs) | proxy Set Input | yes | yes (`SI`, `Z2`) |
| Volume main / Zone 2 | proxy Set / Ramp / Pulse | yes, with defects (see §4) | yes |
| Mute main / Zone 2 | proxy Mute On/Off | yes | yes |
| Surround mode (17 modes) + Quick Select 1-5 (main and Zone 2) | proxy Set Surround | yes | **no** (§4) |
| Tone control on/off, Bass/Treble up/down | surround combo entries, proxy Pulse | on/off discrete, levels up/down only | no |
| ECO mode, dimmer, video select (SV), HDMI out 1/2/auto, HDMI audio out amp/TV, HDMI control on/off, audio input mode (SD), all-zone stereo, picture mode, MultEQ mode, Graphic EQ, Headphone EQ, Dynamic EQ, Dynamic Volume, Restorer | DSC | yes | no |
| Menu navigation (cursor, enter, return, option, info) | proxy navigation | keypress | n/a |
| Tuner AM/FM, frequency, presets | tuner proxy | yes | frequency yes, preset no |
| Bluetooth transport | media_player proxy (IR-code keys) | keypress | no |

## 3. The differential: receiver functions with no discrete control in Control4

Each row is supported by the receiver (PROTO V unless marked) and reachable from neither the driver's commands nor Programming.

| # | Function | Receiver command(s) | Notes |
|---|---|---|---|
| G1 | **Sleep timer** main / Zone 2 | `SLPOFF`, `SLP001..120`; `Z2SLP…` | none in driver |
| G2 | **Auto standby** | `STBY15M/30M/60M/OFF`, `Z2STBY…` | none |
| G3 | **Quick Select store** (memorise the current state into 1-5) | `MSQUICKn MEMORY`, `Z2QUICKn MEMORY` | recall exists; store does not |
| G4 | **Channel levels** per speaker, reset | `CV<ch> nn` (38-62), `CVZRL` | driver only has an IR "CH LEVEL" menu toggle |
| G5 | **Subwoofer level** / on-off | `PSSWL nn`, `PSSWR ON/OFF` | none |
| G6 | **Dialogue level** | `PSDIC nn` (00-06) | none (Dialogue Enhancer is N/A on X2x00) |
| G7 | **LFE level** | `PSLFE nn` (00-10) | none |
| G8 | **Audyssey reference level offset** | `PSREFLEV 0/5/10/15` | MultEQ, DynEQ and DynVol exist. RefLev does not. |
| G9 | **Loudness management, Cinema EQ, DRC, Neural:X, Speaker Virtualizer, Room size** | `PSLOM`, `PSCINEMA EQ.`, `PSDRC AUTO/LOW/MID/HI/OFF`, `PSNEURAL`, `PSSPV` (A), `PSRSZ` | none |
| G10 | **Audio delay (lip sync)** / surround delay | `PSDELAY nnn` (0-500 ms), `PSDEL nnn` | none |
| G11 | **Bass / treble absolute** with feedback | `PSBAS nn`, `PSTRE nn` (44-56) | the proxy Set exists but is defective (§4, D3) |
| G12 | **Surround modes beyond the 17**: Dolby Surround upmix, Dolby Atmos, DTS:X, DTS Neural:X, DTS Virtual:X, Multi-ch Stereo variants, `MSLEFT/RIGHT` | `MSDOLBY …`, `MSDTS …`, `MSNEURAL:X`, `MSVIRTUAL:X` | only "Dolby Digital" and "DTS Surround" are in the combo. The receiver picks a decoder+upmix name per stream, so only some names are valid at a given time (HW?). |
| G13 | **Speaker preset 1/2**, **Front A/B**, **Bluetooth transmitter** | `SPPR 1/2` (A), `PSFRONT SPA/SPB/A+B`, `BTTX ON/OFF/SP/BT` (A) | none. Front A/B needs the amp assign to be "Front B". |
| G14 | **Video processing mode / scaler / aspect** | `VSVPMAUTO/GAME/MOVI/BYP`, `VSSC…`/`VSSCH…`, `VSASP…` | picture mode exists. These do not. "Game" VPM matters for the Xbox. |
| G15 | **Panel / remote lock** | `SYPANEL LOCK ON/OFF`, `SYREMOTE LOCK ON/OFF` | only as a property (Panel Key Lock), not programmable |
| G16 | **Zone 2 extras**: follow main source, channel levels, quick select store | `Z2SOURCE`, `Z2CVFL/FR nn`, `Z2QUICKn MEMORY` | none |
| G17 | **Tuner preset store**, band auto/manual | `TPANMEM nn`, `TMANAUTO/MANUAL` | none |
| G18 | **HEOS**: play/pause/next, now playing, HEOS favorites, HEOS quick selects | HEOS CLI (TCP 1255) `player/set_play_state`, `browse/play_preset`, `get_now_playing_media` | HEOS Music is input-only in C4 |
| G19 | **Repeat / random discrete** | `NS9H/I/J`, `NS9K/M` (A on X2600H) | the driver table has them, but driver.xml lists only the IR toggles `REPEAT`/`RANDOM` |
| G20 | **Max volume** (read) | HTTP `GetAllZoneVolume` `limit`, `MVMAX` | read-only on this receiver: no set command exists |

## 4. Defects in what the driver does expose

| # | Defect | Effect in programming/UI | Evidence |
|---|---|---|---|
| D1 | **Surround feedback is thrown away.** `MS` replies are matched and ignored. The proxy is told the mode only when C4 itself sets it, and is told the commanded id (a Quick Select id or "Tone Control ON" counts as a "surround mode"). | "Surround Sound Changes" never fires for remote/auto/input-driven changes. "Current Surround =" is wrong after any change not made by C4, and after selecting a Quick Select or a tone entry. | CODE `processSerial`, `CMDS.SET_SURROUND_MODE` |
| D2 | **No feedback for bass, treble or any PS/CV/VS setting.** `BASS_LEVEL_CHANGED`/`TREBLE_LEVEL_CHANGED` are never sent. | The bass/treble variables stay at 0. There is nothing to write a conditional against. | CODE |
| D3 | **Bass/Treble "Set" only acts on raw Denon values 44-56** and silently drops anything else. Composer's Set spin defaults to 1. | "Set Bass 1" does nothing. The usable values (44-56) are undiscoverable from the UI. | CODE `SET_BASS_LEVEL`; HW? what the proxy sends |
| D4 | **Volume scale**: proxy 0-100 is sent as `MV00-98` (1 % = 1 dB, whole dB only, >98 clamped). Feedback maps 98 to 100. Half-dB steps are lost. | Volume % in C4 is really dB+80. Set 50 % = -30 dB. "Max" lands at +18 dB. Feedback reads 2 points high at the top. | CODE `SET_VOLUME_LEVEL`, `VOLUME_STATUS_MAIN` |
| D5 | **Loudness On/Off/Toggle has no handler.** | Silently does nothing (the nearest Denon function is `PSLOM`, G9). | CODE (no `LOUDNESS_*` anywhere) |
| D6 | **Mute Toggle has no handler** (only a commented-out block). | Probably does nothing. HW? whether the proxy turns a toggle into MUTE_ON/OFF itself. | CODE |
| D7 | **Toggle-only DSC entries** (`MULTEQ`, `DYNEQ/VOL`, `A-LFC`, `RESTORER`, `REPEAT`, `RANDOM`, `CH_LEVEL`) send IR codes that cycle the setting or open a menu. | Not discrete. They are harmless where a discrete sibling exists, but `REPEAT`/`RANDOM` have no discrete sibling exposed. | CODE |
| D8 | **A-LFC entries** are listed, but Audyssey LFC is X3x00-and-up per both protocol sheets. | Likely does nothing on the X2600H (HW?). | PROTO N/A-X2 |
| D9 | Zone 2 surround and tone: the tone entries only act on the main zone (Zone 2 tone is N/A on X2x00). This is consistent, but the Zone 2 output combo implies otherwise. | cosmetic | CODE, PROTO |
| D10 | **Zero driver events/conditionals/variables**, so no "when ECO/dimmer/sleep/HDMI out/audio format changes" and no "if Atmos is playing". | Programming can only react to power, input, volume, mute and (broken) surround. | COMPOSER |

## 5. Constraint that shapes any companion driver

- **The installed driver owns telnet (one connection at a time).** A companion that opens port 23 would knock the official driver off, or be refused (PROTO §2, the exact behaviour is HW?). That is not acceptable.
- What a companion can use without touching port 23:
  - **HTTP control**: `GET /goform/formiPhoneAppDirect.xml?<telnet command>` sends *any* telnet command string. This covers every set command in §3 except HEOS. There is no reply, so state must be read separately. (PROTO §3, X2600H port presumed 8080: HW?)
  - **HTTP state**: `AppCommand.xml` / `AppCommand0300.xml` (power, sources, volume with max limit, surround, tone, Audyssey, audio/video signal info, quick select names) and the zone status XML. This is polling only, with no events. A 2-5 s poll while the zone is on would give feedback for D1, D2 and D10 as companion events and conditionals.
  - **HEOS CLI, TCP 1255**: up to 32 connections, JSON events (`register_for_change_events`). This covers G18 with live push.
- The settings the HTTP status calls cannot read (e.g. `PSDIC`, `PSLFE`, `PSDELAY`, `SLP`, `STBY`, `SPPR`) can be set but not read back by a companion. Their state would be "last commanded", and the companion should say so. HW? whether AppCommand0300 exposes more than the inventory lists.
- A side effect worth knowing: commands sent over HTTP produce telnet events on the official driver's connection. The official driver already ignores the ones it doesn't parse, and it *does* parse `SI`/`MV`/`MU`/`ZM`, so its own state stays right when the companion changes input or volume.
- The companion cannot fix the stock receiver proxy's surround state (D1), because it does not own that proxy. It can only publish its own correct "Surround mode" variable, event and conditional beside it.

## 6. Open questions for hardware (each one is read-only or a single harmless set)

1. Which HTTP port answers on the X2600H (8080 expected), and does `formiPhoneAppDirect.xml` accept commands while the official driver holds telnet?
2. Does `AppCommand0300` on this firmware answer `GetAudioInfo`, `GetSurroundModeStatus`, `GetToneControl` and `GetAudyssey`?
3. What a second telnet connection does to the first (only to document why the companion stays off port 23; not needed if HTTP works).
4. Whether the receiver proxy turns MUTE_TOGGLE into MUTE_ON/OFF itself (D6), and what SET_BASS_LEVEL sends from Composer's spin (D3).
5. Whether `NS9H…` (repeat/random) still work on this generation or only through the HEOS CLI.
