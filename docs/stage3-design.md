# Stage 3 contract: surround, tone, tuner and the Programming surface (#20)

Status: **built** (§10), 2026-12-09, branch `feature/stage3-20`. It implements [`design.md`](design.md) D7 (§7), D19, D20 and D25, plus the tuner of §6, on top of stages 1 and 2 ([`session-design.md`](session-design.md), [`stage2-design.md`](stage2-design.md)). Receiver identity and discovery (D2, D9, D15, D18) are stage 3b (#21).

Conventions as before: Lua 5.1, tabs, `.luacheckrc`, busted specs, injected deps `{now, after, log}`. Only `dn/runtime.lua` and `driver.lua` touch `C4`. State comes only from the receiver (D3): no notification, variable or event is ever sent because we asked for something, only because the receiver said so.

## 0. Who owns what

| Piece | Files | Owner |
|---|---|---|
| Surround and tone | `dn/surround.lua`, `dn/sound.lua`, `tests/spec/surround_spec.lua`, `tests/spec/sound_spec.lua` | agent A |
| Tuner | `dn/tuner.lua`, the tuner parts of `dn/parser.lua` and `dn/state.lua`, `tests/spec/tuner_spec.lua`, the tuner rows of `parser_spec.lua` and `state_spec.lua` | agent B |
| Programming surface | `dn/surface.lua`, `dn/programming.lua`, the variable and event wrappers in `dn/runtime.lua`, the same in `tests/helpers/fake_c4.lua`, `tools/gen_surface.lua`, `tests/spec/surface_spec.lua`, `tests/spec/programming_spec.lua` | agent C |
| Frozen surface (D19) | `tools/frozen_surface.py`, `docs/frozen-surface.json`, `tools/tests/test_frozen_surface.py` | agent D |
| Integration | `driver.lua`, `driver.xml` (outside the generated regions), `dn/avproxy.lua`, `dn/session.lua` (probe), `tools/check.sh`, docs, avrsim follow-up | coordinator |

## 1. Probe additions (coordinator, `dn/session.lua`)

Added to `M.PROBE` before `CV?` (which stays last): `PSCLV ?`, `PSNEURAL ?`, `PSRSZ ?`, `PSSPV ?`, `PSCES ?`, `PSFRONT?`, `BTTX ?`, `VSMONI ?`, `VSAUDIO ?`, `VSVPM ?`, `PV?`, `Z2QUICK ?`, `TMAN?`, `TFAN?`, `TPAN?`. The parser already maps every reply family (session-design §3). The avrsim engine follows the list (follow rule).

## 2. Surround (D20) and tone: `dn.surround`, `dn.sound` (agent A)

### 2.1 `dn.surround`: the list

`surround.MODES`: an array of `{id, name, wire}` in Navigator order. `name` is what Navigator shows; `wire` is the `MS` argument, which is also what the receiver reports for it.

- Contents: every mode of INV §7 that the X2600H can select or report: the genre, direct and stereo families, then the Dolby, DTS and multi-channel-in families, **both** naming families (S1 `DOLBY SURROUND`/`D+DS` style and S2 `DOLBY AUDIO-*`/`NEURAL:X` style), since which one this firmware uses is not known. Left out: IMAX, Auro-3D, Japan AAC, the three `---` modes (`WIDE SCREEN`, `SUPER STADIUM`, `CLASSIC CONCERT`), Quick Select and tone (they are Programming commands, §4).
- The sheet's typo `DOLBY AUDIO-DD+ +NERUAL:X` is entered as `DOLBY AUDIO-DD+ +NEURAL:X`, with the typo as an extra report alias.
- **Ids are permanent** (D20, frozen by D19). The 17 names the stock driver also lists keep its ids: Matrix 21603, Jazz Club 21604, Rock Arena 21605, Stereo 21606, Video Game 21607, Virtual 21608, Mono Movie 21609, Direct 21618, Dolby Digital 21619, DTS Surround 21620, Movie 21630, Music 21631, Game 21632, Auto 21633, Pure Direct 21695, MCH Stereo 21697. Every other mode gets the next id from 30001 up, in INV §7 order.
- `surround.by_id(id)`, `surround.resolve(report)` → mode or nil. `resolve` also maps the aliases: `DSD DIRECT` → Direct, `DSD PURE DIRECT` → Pure Direct, `MS7.1IN`-style event-only names to their family where INV §7 says so, and nothing else.
- `surround.command(id)` → `"MS" .. wire`; `surround.NEXT = "MSRIGHT"`, `surround.PREVIOUS = "MSLEFT"`.
- `surround.capability()` → the `surround_modes` capability XML body, in the stock driver's element shape (`<NAME id="…">name</NAME>` is not assumed: agent A checks FUND `12_capabilities` and the receiver proxy capability page, and writes what they document).

### 2.2 `dn.sound`: the proxy side

`sound.new(deps, session, notify)`, the same shape as `dn.avproxy`:
- `:command(cmd, params)` → `"sent" | "ignored" | "refused" | nil` (nil = not a sound command). Parameter names in any case (as avproxy).
- `:on_change(path, value)`, `:on_probe_done()`, `:stop()`.

Commands on 5001 (main zone only; any `OUTPUT` other than 4000 or 2000, or none meaning main, is "ignored" and logged):

| Command | Wire | Notes |
|---|---|---|
| `SET_SURROUND_MODE {SURROUND_MODE}` | `surround.command(id)`, key `MS` | unknown id → "refused" |
| `SURROUND_MODE_NEXT`/`_PREVIOUS` (if the proxy sends them; agent A checks PP `21`) | `MSRIGHT`/`MSLEFT` | |
| `SET_BASS_LEVEL {LEVEL}` | `PSTONE CTRL ON` (only when state says tone is not on), then `PSBAS nn`, key `BAS` | LEVEL is the receiver number 44-56 (50 = 0 dB), as the stock driver uses; clamped |
| `SET_TREBLE_LEVEL {LEVEL}` | same with `PSTRE`, key `TRE` | |
| `PULSE_BASS_UP/DOWN`, `PULSE_TREBLE_UP/DOWN` | one 1 dB step from the last known level (or `PSBAS UP/DOWN` when unknown), keyed | |
| `START_*`/`STOP_*` bass and treble | the pulse once at START, nothing at STOP (no ramp: 13 steps) | |

Notifications (D3, from state changes only, main zone, `OUTPUT=4000`): `SURROUND_MODE_CHANGED {SURROUND_MODE=id}` when `main.surround` resolves to a mode (none for an unknown name; the variable still shows the text, §4); `BASS_LEVEL_CHANGED {LEVEL}` and `TREBLE_LEVEL_CHANGED {LEVEL}` in receiver numbers. Nothing during the silent connect read; the whole set once in `on_probe_done` (K30, as avproxy).

Driver.xml capabilities (coordinator): `has_discrete_surround_mode_select` True, `has_toad_surround_mode_select` False, `surround_modes` from `surround.capability()`, `has_discrete_bass_control`, `has_up_down_bass_control`, `has_discrete_treble_control`, `has_up_down_treble_control` True; balance and loudness stay absent.

## 3. Tuner: `dn.tuner` (agent B)

### 3.1 The frequency format (fix in `dn.parser`)

The stock driver, which works on this receiver, reads and writes `TFAN` as `nnnn.nn` with the point removed: FM in MHz (`010570` = 105.70 MHz), AM in kHz (`101000` = 1010 kHz). AM values are therefore ≥ `053000` and FM values ≤ `010800`. Our inventory (INV §10, "TFAN105000 = FM 105.00") and the stage-1 parser have it the other way round. **This contract follows the stock driver**; hardware check 13 (§8) confirms it with one read-only `TFAN?`.

Parser: `TFAN` + 6 digits `n`: `n >= 50000` → `{kind="tuner", key="freq", band="AM", value=floor(n / 100)}` (kHz); otherwise `{kind="tuner", key="freq", band="FM", value=n}` (10 kHz units, the proxy's FM channel: 10570). `freq_raw` goes away. State: `tuner.freq` holds the value and `tuner.band` the band (`"AM"`/`"FM"`), both set from one event; `TMAN` keeps writing `tuner.band` (`AM`/`FM`) or `tuner.mode` (`AUTO`/`MANUAL`).

### 3.2 `dn.tuner`

`tuner.new(deps, session, notify)` with `:command(cmd, params)`, `:on_change`, `:on_probe_done`, `:stop()` as in §2.2. Commands arrive on proxy 5002.

| Command | Wire | Notes |
|---|---|---|
| `SET_CHANNEL {CHANNEL, BANDTYPE?}` | `TMANFM`/`TMANAM` first when the band differs from the state's, then `TFAN` + 6 digits | CHANNEL forms: `"105.7"` (has a point → FM MHz), integer ≥ 8750 → FM in 10 kHz, integer 520-1710 → AM kHz; `BANDTYPE` (`FM`, `AM`, `FMBand`, `AMBand`) wins over the guess. Out of range → "refused". Key `TF`. |
| `TUNE_UP`/`TUNE_DOWN` (and `PULSE_` forms if the proxy sends them) | `TFANUP`/`TFANDOWN` | |
| `PULSE_CH_UP`/`PULSE_CH_DOWN`, `PRESET_UP`/`PRESET_DOWN` | `TPANUP`/`TPANDOWN` | channel up/down walks presets, as the stock driver's capabilities say |
| `SET_PRESET {PRESET}` | `TPAN%02d` of PRESET + 1 | the stock driver treats PRESET as 0-based; check C10 (§8). Outside 1-56 after the shift → "refused". |
| `SET_INPUT {INPUT}` on 5002 | 3020 → `TMANAM`, 3021 → `TMANFM` | |
| `START_CH_UP`/`START_CH_DOWN` | `TPANUP`/`TPANDOWN` | one step a press (#51) |
| `SKIP_FWD`/`SKIP_REV` | `TFANUP`/`TFANDOWN` | #51 |
| `INPUT_TOGGLE` | `TMANAM` when the state's band is FM, `TMANFM` when AM | refused while the band is unknown (#51) |
| `REQUEST_CURRENT_MEDIA_INFO` | `TMAN?` then `TFAN?` | answers reach the proxy through state (#51) |
| other `START_*`/`STOP_*`, `SCAN_*`, `SEARCH_*`, digits, `ON`, `OFF` | nothing ("ignored", logged) | no ramps; no search capability; plain ON/OFF ignored as D24 |

The tuner never selects the receiver's input: the room's source selection does that through 4011→3011 (stage 2). The stock driver does not either: its `SET_CHANNEL` selects the AM/FM band (when it differs from the last one it set), not the TUNER input (corrected in #51).

After a band select (`SET_CHANNEL` with a band change, `SET_INPUT`, `INPUT_TOGGLE`) the queue holds before the next command: `M.BAND_PAUSE_MS`, FM 2000 ms and AM 1250 ms, passed as `meta.pause_ms` on a `kind = "input"` command (#51, PF5).

Proxy ON/OFF (#51, PF6): `on_change` of `main.input` or `main.power` (and `on_probe_done`) sends `ON` to 5002 when `main.input` is `TUNER` and `main.power` is `on`, then the channel from state; `OFF` when either stops being so. Never from a command sent.

Notifications to 5002, from state only: on a change of `tuner.freq` or `tuner.band`, `INPUT_CHANGED {INPUT=3020|3021, BANDTYPE="AMBand"|"FMBand", MINCHANNEL, MAXCHANNEL, CHANNELSPACING}` then at once `CHANNEL_CHANGED {CHANNEL}` (PP `26/_1`, `_2`: both, in that order). US limits: FM 8750-10790 spacing 20; AM 520-1710 spacing 10. Our antenna ids are 3020/3021, so `BANDTYPE` is always sent (the id rule of PP `26/_1` does not apply to them). Presets have no proxy notification; they are a variable (§4). The set once in `on_probe_done`.

Capabilities (coordinator): `has_tune_up_down` True, `has_preset_up_down` True, `has_discrete_preset` True, `preset_count` 56, `has_discrete_channel_select` True, `has_search_up_down` False, `has_feedback` True, `preface_band_with_tuner` True (as the stock driver; agent B checks PP `25` for each and says if one is not a tuner capability).

## 4. The Programming surface (D7): `dn.surface`, `dn.programming` (agent C)

### 4.1 One table, three outputs

`dn.surface` is pure data: `surface.COMMANDS`, `surface.VARIABLES`, `surface.EVENTS`, `surface.CONDITIONALS`. From it:
- `dn.programming` runs the commands (`ExecuteCommand` with the command's name) and keeps the variables, events and conditionals;
- `tools/gen_surface.lua` (run with `lua5.1`) rewrites the regions of `driver.xml` between `<!-- surface:commands -->`…`<!-- /surface:commands -->`, and the same for `events` and `conditionals` (the coordinator places the markers). `tools/gen_surface.lua --check` exits 1 when `driver.xml` is not what it would write; `tools/check.sh` runs it.

Every command, parameter, variable, event and conditional name and every event id is frozen at 1.0 (D19). Agent C reads FUND `9_commands`, `10_conditionals` (list, number, boolean types and `TestCondition`), `12.5_Events`, API `7_event` (`AddEvent`/`FireEvent`) and `36_variable` (`AddVariable`, `SetVariable`), and writes only what they document. Events and conditionals are declared in `driver.xml`; variables are added at init with `C4:AddVariable` (through runtime wrappers).

### 4.2 Commands

A command entry: `{name, params = {{name, type, values|min,max,step}}, run = <how>, zone_param?}`. `run` is one of:
- `{wire = function(p) → string | {strings}, key = <coalescing key>}`: sent through `session:set` (echo expected) or `session:send` (no reply: the locks, menu keys);
- `{proxy = <command for dn.avproxy, dn.sound or dn.tuner>, params = function(p)}`: so Zone Power, Mute, Set Surround and the tuner rules are the same code as from Navigator.

Parameters are LIST or RANGED (integer or float); a value outside the declared range or list is logged and nothing is sent. Each command needs the zone on only where the receiver needs it; otherwise it is sent and D17 ends it.

| Group | Command (name in Programming) | Parameters | Wire / route | Variable |
|---|---|---|---|---|
| Power | Zone Power | Zone (Main, Zone 2), State (On, Off) | avproxy `CONNECT_OUTPUT`/`DISCONNECT_OUTPUT` 4000/4001 | MAIN_ZONE_POWER, ZONE2_POWER (BOOL) |
| | Receiver Standby | | the action's path (`PWSTANDBY`, key `PW`) | |
| | Sleep Timer | Zone, Minutes (Off, 10…120 by 10) | `SLPOFF`/`SLP010`…, `Z2SLP…` | MAIN_SLEEP_TIMER, ZONE2_SLEEP_TIMER (NUMBER, 0 = off) |
| | Auto Standby | Zone, Time (main: Off, 15, 30, 60 min; Zone 2: Off, 2, 4, 8 h) | `STBYOFF`/`STBY15M`…, `Z2STBYOFF`/`Z2STBY2H`… | MAIN_AUTO_STANDBY, ZONE2_AUTO_STANDBY (STRING) |
| | ECO Mode | On, Auto, Off | `ECOON`/`ECOAUTO`/`ECOOFF` | ECO_MODE |
| Display | Dimmer | Bright, Dim, Dark, Off | `DIM BRI`/`DIM DIM`/`DIM DAR`/`DIM OFF` | DIMMER |
| | Panel Lock, Remote Lock | per INV §9 (agent C copies the strings; a lock without a documented string is left out and listed) | `send`, no reply | none |
| Volume | Set Volume (dB) | Zone, dB (main −80…+18 by 0.5; Zone 2 by 1) | avproxy `set_half(z, half)` (new, coordinator: the cap applies) | MAIN_VOLUME_DB, ZONE2_VOLUME_DB (FLOAT) |
| | Mute | Zone, State (On, Off, Toggle) | avproxy `MUTE_ON`/`MUTE_OFF`/`MUTE_TOGGLE` | MAIN_MUTE, ZONE2_MUTE (BOOL) |
| Quick Select | Quick Select Recall | Zone, Number (1-4) | `MSQUICKn`, `Z2QUICKn` | MAIN_QUICK_SELECT, ZONE2_QUICK_SELECT (NUMBER, 0 = none) |
| | Quick Select Store | Zone, Number, Confirm (a list with the single value "Overwrite") | `MSQUICKn MEMORY`, `Z2QUICKn MEMORY` | |
| Surround | Set Surround Mode | Mode (the §2.1 list, by name) | sound `SET_SURROUND_MODE` | SURROUND_MODE (STRING: the receiver's own text) |
| | Next / Previous Surround Mode | | `MSRIGHT`/`MSLEFT` | |
| Tone | Tone Control | On, Off | `PSTONE CTRL ON/OFF` | TONE_CONTROL (BOOL) |
| | Bass, Treble | dB −6…+6 by 1 | `PSBAS 44`…`56`, `PSTRE …` | BASS_DB, TREBLE_DB (NUMBER) |
| Levels | Channel Level | Channel (FL FR C SW SL SR SB SBL SBR FHL FHR TFL TFR TML TMR FDL FDR SDL SDR), dB −12…+12 by 0.5 | `CV<ch> nn` / `nn5` | none (19 channels: command only) |
| | Reset Channel Levels | | `CVZRL` | |
| | Subwoofer Level, Center Level | dB −12…+12 by 0.5 | `PSSWL nn`, `PSCLV nn` | SUBWOOFER_LEVEL_DB, CENTER_LEVEL_DB (FLOAT) |
| | Dialog Control | 0-6 | `PSDIC 00`…`06` | DIALOG_CONTROL |
| | LFE Level | dB −10…0 | `PSLFE 10`…`00` | LFE_LEVEL_DB |
| Audyssey | MultEQ | Reference, L/R Bypass, Flat, Off | `PSMULTEQ:AUDYSSEY/BYP.LR/FLAT/OFF` | MULTEQ |
| | Dynamic EQ | On, Off | `PSDYNEQ ON/OFF` | DYNAMIC_EQ (BOOL) |
| | Reference Level Offset | 0, 5, 10, 15 | `PSREFLEV n` | REFERENCE_LEVEL_OFFSET |
| | Dynamic Volume | Off, Light, Medium, Heavy | `PSDYNVOL OFF/LIT/MED/HEV` | DYNAMIC_VOLUME |
| Processing | Loudness Management, Cinema EQ, Neural:X, Graphic EQ, Headphone EQ, Speaker Virtualizer, Center Spread | On, Off | `PSLOM`, `PSCINEMA EQ.`, `PSNEURAL`, `PSGEQ`, `PSHEQ`, `PSSPV`, `PSCES` | one BOOL each |
| | Dynamic Compression | Auto, Low, Medium, High, Off | `PSDRC AUTO/LOW/MID/HI/OFF` | DYNAMIC_COMPRESSION |
| | Restorer | Off, Low, Medium, High | `PSRSTR OFF/LOW/MED/HI` | RESTORER |
| | Audio Delay | 0-500 ms | `PSDELAY %03d` | AUDIO_DELAY_MS |
| | Room Size | Small, Medium-Small, Medium, Medium-Large, Large | `PSRSZ S/MS/M/ML/L` | ROOM_SIZE |
| Speakers | Front Speakers | A, B, A+B | `PSFRONT SPA/SPB/A+B` | FRONT_SPEAKERS |
| | Bluetooth Transmitter | Off, Bluetooth + Speakers, Bluetooth Only | `BTTX OFF`; `BTTX ON` then `BTTX SP`/`BTTX BT` | BLUETOOTH_TRANSMITTER |
| Video | HDMI Output | Auto, Monitor 1, Monitor 2 | `VSMONIAUTO/1/2` | HDMI_OUTPUT |
| | HDMI Audio Out | AVR, TV | `VSAUDIO AMP/TV` | HDMI_AUDIO_OUT |
| | Video Processing | Auto, Game, Movie, Bypass | `VSVPMAUTO/GAME/MOVI/BYP` | VIDEO_PROCESSING |
| | Picture Mode | Off, Standard, Movie, Vivid, Streaming, ISF Day, ISF Night, Custom | `PVOFF/STD/MOV/VVD/STM/DAY/NGT/CTM` | PICTURE_MODE |
| | Video Select | Off, On, or a source (the §1 sources with video) | `SVOFF`/`SVON`/`SV<code>` | VIDEO_SELECT |
| | Audio Input Mode | Auto, HDMI, Digital, Analog | `SDAUTO/SDHDMI/SDDIGITAL/SDANALOG` | AUDIO_INPUT_MODE |
| Zones | All Zone Stereo | On, Off | `MNZST ON/OFF` | ALL_ZONE_STEREO (BOOL) |
| | Zone 2 Follows Main | | `Z2SOURCE` (key `Z2SI`) | |
| Tuner | Tuner Band | AM, FM | tuner `SET_INPUT` 3020/3021 | TUNER_BAND |
| | Tuner Preset | 1-56 | `TPAN%02d` | TUNER_PRESET (NUMBER, 0 = none: `TPANOFF`) |
| | Tuner Preset Store | 1-56, Confirm ("Overwrite") | `TPANMEM%02d` | |
| Read-only | | | | VOLUME_LIMIT_DB (FLOAT, from `MVMAX`), ZONE2_AVAILABLE (BOOL), TUNER_FREQUENCY (STRING, "FM 105.70" / "AM 1010") |

Agent C checks each wire string against INV §4-§10 and the probe; one that is not there is left out and listed in its hand-back.

### 4.3 Variables, events, conditionals

- Each variable has a state path and a formatter (state value → variable value). `dn.programming` sets it from `on_change` and once from `on_probe_done`; during the silent connect read nothing changes. An unknown state leaves the variable at its initial value ("", 0 or false), never a guess.
- Each variable has one event, "<Variable as words> Changed" (e.g. "Surround Mode Changed"), fired after `SetVariable` when the value really changed. Event ids are numbered from 1 in table order and frozen.
- Conditionals: one per LIST-valued and BOOL variable ("Surround Mode is", "Dynamic EQ is On"), answered by `TestCondition` from the variable's current value, per FUND `10_conditionals`.
- Variable writes from Programming (`OnVariableChanged`) are not accepted: variables are read-only (`readonly` flag as API `_1-AddVariable` documents).

## 5. Frozen surface (D19): `tools/frozen_surface.py` (agent D)

`python3 -I tools/frozen_surface.py` reads `src/realavr_x2600h/driver.xml` and writes or checks `docs/frozen-surface.json`: proxies and their binding ids, every connection (id, name, type, classes, proxybindingid), capabilities (name and value; `surround_modes` as id → name), properties (name and type), actions, commands (name, parameter names, types, list values), events (id, name), conditionals (name), and the variable list from `dn/surface.lua` (via `lua5.1 -e` printing JSON-ish lines, or by parsing the table text; agent D picks and says which).
- `--write` regenerates; default is check. Before 1.0 (driver.xml `<version>` below the 1.0 marker in the manifest, `"frozen": false`) any difference prints and exits 1 so the coordinator regenerates on purpose. With `"frozen": true` a difference that only adds passes; a removal or a change fails with the item named.
- Stdlib only (`xml.etree`, `json`), `-I` safe. Unit tests with `unittest` under `tools/tests/`. The coordinator adds a `frozen` step to `tools/check.sh`.

## 6. Integration (coordinator)

- `driver.lua`: `ReceivedFromProxy` routes 5001 sound commands to `dn.sound` (before avproxy), 5002 to `dn.tuner`; `ExecuteCommand` routes non-action commands to `dn.programming`; `on_change`/`on_probe_done` fan out to avproxy, sound, tuner and programming; `TestCondition` to programming.
- `dn.avproxy`: `set_half(z, half)` for Set Volume (dB), with the cap and hold rules of `SET_VOLUME_LEVEL`.
- `driver.xml`: capabilities of §2.2 and §3.2, the generated regions, no change to connection ids (D21).
- avrsim: the probe list in the engine; the new modules are not in the sim (they add queue traffic only); parity and the fixture are rerun.

## 7. Compared with the stock Denon driver

| Area | Stock driver | RealAVR | Why |
|---|---|---|---|
| Surround feedback | Sends `SURROUND_MODE_CHANGED` when asked, not from the receiver | From the receiver's `MS` reports only | D3 |
| Surround list | 17 modes plus Quick Select and tone items in the list | The full X2600H superset (D20); Quick Select and tone as Programming commands | D20 |
| Surround ids | its own | the same ids for the 17 shared modes | |
| Bass/treble | Raw 44-56, `PSTONE CTRL ON` before each set; no feedback | Same scale and the same tone-on step (only when off); feedback from the receiver | D3 |
| Tuner frequency | `nnnn.nn` format | the same (our inventory had it reversed) | |
| Tuner presets | Addresses a preset as a letter A-G plus 1-8; PRESET + 1 | Sends `TPANnn` (01-56) of PRESET + 1, from the sheet; the numbering is the same, the wire form differs on purpose | check C10 on hardware (#51) |
| Tuner and input | `SET_CHANNEL` selects the AM/FM band, and only when it differs from the band it last set; it does not select the TUNER input | the same: the band first when it differs from the receiver's, never an input | rooms select sources (K18); corrected in #51 |
| Band change pause | holds the queue 2 s after an FM band select and its input pause (1.25 s) after an AM one | the same (`meta.pause_ms`: FM 2000, AM 1250), so the frequency that follows is not lost | PF5, #51 |
| Tuner proxy ON/OFF | ON when the input becomes the tuner, OFF when it leaves or the main zone goes off | the same, from the receiver's `main.input` and `main.power` reports only; ON is followed by the channel from state | PF6, #51 |
| Tuner keys | `START_CH_UP/DOWN` step the preset, `SKIP_FWD/REV` step the frequency, `INPUT_TOGGLE` flips AM/FM, `REQUEST_CURRENT_MEDIA_INFO` re-reads the band | the same (`TPANUP/DOWN`, `TFANUP/DOWN`, band flip, `TMAN?` and `TFAN?`); one step a `START_CH_*`, the `STOP_CH_*` ignored; `SCAN_*` stay out (no discrete command, D8) | PF7, #51 |
| Tuner band limits | placeholder values; reports 520 kHz as the AM minimum | US FM 8750-10790/20, AM 520-1710/10 (520 as the stock driver reports) | PP 26; PF7 |
| Programming commands | 70 one-shot commands (`DIMMER_DIM`, `MULTEQ_FLAT`, …), no variables, no events | parameterised commands with variables, events and conditionals | D7 |
| Repeat, Random, Restart, Option | present | absent (no discrete command on this generation; Restart: never-send list D8) | D8 |

## 8. Hardware checks added

- **13** (`edge-cases-receiver.md`, read-only): one `TFAN?` with the tuner on a known FM and a known AM station confirms the `nnnn.nn` format (§3.1).
- **C10** (`edge-cases-control4.md`, test install): Navigator's preset 1 recalls `TPAN01`; the bass slider moves `PSBAS` by one step per notch.

## 9. Done

- Each module has its spec; every table row has a spec row (wire out, echo in, notification or variable out).
- `busted`, `luacheck`, `tools/check.sh` (with the new `surface` and `frozen` steps) pass; `tools/build.sh` builds.
- avrsim parity 0 and the fixture regenerated.
- `CHANGELOG.md` `Unreleased` gains the stage-3 line; the Documentation tab lists the Programming surface by group.

## 10. As built

- **Surround:** 113 modes; the 16 shared names keep the stock ids (§2.1 said 17: Standard is not an X2600H mode), the rest are 30001-30097. The S1 naming family is inferred from the X2400H naming and marked ASSUMED in `dn/surround.lua`. The capability body is `<surround_mode><id/><name/></surround_mode>` elements (FUND `26.5_jumpstart/_3-Configuration`), generated into `driver.xml` by `tools/gen_surface.lua` from `dn.surround`. The receiver proxy documents no next/previous command, only `PULSE_SUR_UP`, which sends `MSRIGHT`; Programming has Next and Previous.
- **Tuner:** the proxy's own names are `PULSE_CHANNEL_UP/DOWN` and `SET_PRESET {PresetNum}`; both spellings are accepted. `has_channel_up_down` is declared too. A band change goes out with `send` (its echo is the `TFAN` line).
- **Programming:** 52 commands, 51 variables, 51 events, 35 conditionals. Conditionals sit inside `<config>` (FUND `10_conditionals`). The first fill after a connect sets variables without events; later changes fire them. Bass and Treble route through `dn.sound` (tone-on step). Bluetooth Transmitter, Zone 2 Follows Main, the locks, the Store commands and Reset Channel Levels are sent without an echo wait (reply wording not documented).
- **Probe:** 55 queries. avrsim: parity 0 on 20 000 trials, GPU = CPU on 262 144; 10⁶ trials add no counter kind; the #14 counters rise about 10 % with the longer read.
- `PSCLV` was added to the parser (`settings.CLV`, dB).

