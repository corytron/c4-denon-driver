# Session layer contract (build stage 1)

Status: **contract**, 2026-12-08, issue #9, branch `feature/session-layer-9`. Implements [`design.md`](design.md) D2, D3, D5, D6, D13 (the retry), D16 and D17. This is the one text every stage-1 agent builds against.

Conventions:
- Lua 5.1 (LuaJIT on the controller), tabs, `.luacheckrc`, busted specs under `tests/spec/`, module search path `src/realavr_x2600h/?.lua` (modules are `dn.*`).
- No globals except the DriverWorks entry points in `driver.lua`.
- Every module is pure Lua with its dependencies **injected**, so the same code runs under busted, under the fake runtime and (by replay) against the GPU sim. The only file that touches `C4` is `dn/runtime.lua`.

## 1. Injected dependencies

A `deps` table is passed to every constructor:

| Field | Type | Meaning |
|---|---|---|
| `now()` | → number | milliseconds, monotonic enough for the driver (production: `C4:GetTime()`, API `34_timer/_2-GetTime.md`, OS 3.2.3+) |
| `after(ms, fn)` | → handle with `:cancel()` | one-shot timer (production: `C4:SetTimer(ms, fn)`, API `34_timer/_1-SetTimer.md`; never called during `OnDriverInit`) |
| `log` | the `dn.log` module | `info`, `debug` |

`dn/runtime.lua` (coordinator) builds the production `deps`, and `tests/helpers/fake_c4.lua` builds a virtual-clock one (§6).

## 2. Wire format (INV §2)

- A frame is ASCII text ending in CR (`\r`, 0x0D), at most 135 bytes. The receiver also sends CR-terminated events. Data arrives in arbitrary chunks (`ReceivedFromNetwork` may hold part of a line or several lines, API `32_serial_network_device/_15-ReceivedFromNetwork.md`).
- Commands are sent as `<command>\r`.

## 3. `dn.parser`: frames to events (agent A)

`parser.new()` returns an object with `:feed(chunk)` → array of complete lines (without CR or stray LF); `parser.new(deps)` takes deps for the 2 s rule. A line over 135 bytes, or a partial line older than 2 s at the next feed, is dropped and counted in `:dropped()`. Empty lines are skipped.

`parser.parse(line)` → one event table, never an error. Fields: `kind`, `zone` ("main" | "zone2" | nil), `key`, `value`, `raw` (always the line). Events by family (INV §4-§10):

| Line examples | Event |
|---|---|
| `PWON`, `PWSTANDBY` | `{kind="power", key="unit", value="on"|"standby"}` |
| `ZMON`, `ZMOFF` | `{kind="power", zone="main", value="on"|"off"}` |
| `Z2ON`, `Z2OFF` | `{kind="power", zone="zone2", value="on"|"off"}` |
| `SIGAME`, `SINET`, `SISAT/CBL` | `{kind="input", zone="main", value="GAME"}` (the receiver's code, verbatim) |
| `Z2GAME`, `Z2SOURCE`, `Z2NET` | `{kind="input", zone="zone2", value=...}`. A `Z2` line is input when its rest is not ON/OFF, a volume, `MU…`, `SLP…`, `STBY…`, `CV…`, `QUICK…` or `PS…` |
| `MV45`, `MV455`, `MV805`, `MV00` | `{kind="volume", zone="main", value=<number, receiver units>}`: 2 digits = whole, 3 digits = half (`455` → 45.5). `value` stays in receiver units (0-98, 80 = 0 dB). |
| `MVMAX 98`, `MVMAX 755` | `{kind="volume_max", zone="main", value=98 | 75.5}` |
| `Z245`, `Z2455` | `{kind="volume", zone="zone2", value=45 | 45.5}` |
| `MUON`, `MUOFF`, `Z2MUON` | `{kind="mute", zone=..., value=true|false}` |
| `MSDOLBY DIGITAL`, `MSQUICK2`, `MSQUICK0` | surround: `{kind="surround", zone="main", value="DOLBY DIGITAL"}`; quick: `{kind="quick", zone="main", value=2}` (0 = none) |
| `Z2QUICK1` | `{kind="quick", zone="zone2", value=1}` |
| `CVFL 50`, `CVFL 505`, `CVSW 00`, `CVEND` | `{kind="channel", key="FL", value=0 | 0.5 | "off"}` in **dB** (38-62, 50 = 0 dB; `00` = "off"); `CVEND` → `{kind="channel_end"}` |
| `Z2CVFL 50` | `{kind="channel", zone="zone2", key="FL", value=0}` |
| `PSBAS 50`, `PSTRE 52`, `PSSWL 50`, `PSDIC 03`, `PSLFE 05`, `PSDELAY 120`, `PSDEL 030`, `PSREFLEV 5` | `{kind="setting", key="BAS"|..., value=<number in the family's unit>}`. Units: BAS/TRE dB (44-56 → −6…+6, 50 = 0); SWL dB (38-62, 50 = 0, `00` → "off"); DIC/LFE/REFLEV as sent (numbers); DELAY/DEL ms |
| `PSTONE CTRL ON`, `PSDYNEQ OFF`, `PSMULTEQ:AUDYSSEY`, `PSDYNVOL MED`, `PSLOM ON`, `PSCINEMA EQ.ON`, `PSDRC AUTO`, `PSRSTR LOW`, `PSNEURAL ON`, `PSGEQ ON`, `PSHEQ OFF`, `PSRSZ M`, `PSSPV ON`, `PSCES ON`, `PSFRONT SPA`, `PSSWR ON` | `{kind="setting", key="TONE CTRL"|"DYNEQ"|"MULTEQ"|"DYNVOL"|"LOM"|"CINEMA EQ"|"DRC"|"RSTR"|"NEURAL"|"GEQ"|"HEQ"|"RSZ"|"SPV"|"CES"|"FRONT"|"SWR", value="ON"|"AUDYSSEY"|...}` (text verbatim, separators `:`/`.`/space removed from the key) |
| `SVGAME`, `SDHDMI`, `SDARC`, `DCAUTO` | `{kind="setting", key="SV"|"SD"|"DC", value=...}` |
| `VSMONI1`, `VSAUDIO AMP`, `VSVPMGAME`, `VSASPFUL`, `VSSC4K` | `{kind="setting", key="VSMONI"|"VSAUDIO"|"VSVPM"|"VSASP"|"VSSC", value=...}` |
| `PVMOV` | `{kind="setting", key="PV", value="MOV"}` |
| `DIM BRI`, `ECOAUTO`, `STBY30M`, `SLPOFF`, `SLP060`, `Z2SLP030`, `Z2STBY2H`, `MNZST ON`, `BTTX ON` | `{kind="setting", key="DIM"|"ECO"|"STBY"|"SLP"|"MNZST"|"BTTX", zone=..., value=...}` (SLP value number of minutes or "OFF") |
| `TFAN105000`, `TFAN000530`, `TPAN05`, `TPANOFF`, `TMANFM`, `TMANAUTO` | frequency: 6 digits; 050000 and above is FM in MHz × 1000 → `{kind="tuner", key="freq", band="FM", value=105.0}`; below that → `{kind="tuner", key="freq_raw", value="000530"}` (AM scaling unverified, INV §10). Preset: `{key="preset", value=5 | "off"}`. Band/mode: `{key="band", value="FM"}`, `{key="mode", value="AUTO"}` |
| `MNMEN ON` | `{kind="menu", value=true}` |
| `SSINFO…`, `SS…`, `VI…`, `OPT…`, `NS…`, `R…` and anything else | `{kind="other", key=<first 2 chars>}` |


## 4. `dn.state`: what the receiver last said (agent A)

`state.new()` holds a nested table `s.main`, `s.zone2`, `s.unit`, `s.settings[key]`, `s.channels[zone][ch]`, `s.tuner`. `:apply(ev)` → `changed` (boolean) and the path (e.g. `"main.volume"`, `"settings.BAS"`, `"channels.main.FL"`; Zone 2 settings as `settings.Z2SLP`), returned even when nothing changed so an echo of an equal value is seen; nil for `other`, `menu` and `channel_end`. Repeated equal values are not changes. Rules:
- **Surround double report** (INV §2): the receiver reports the old mode then the new one. `apply` records every `MS` but marks the path changed only when the value differs from the previous one.
- `kind="other"` and `menu` never change state.
- `:get(path)` reads; `:snapshot()` returns a deep copy (for tests and the sim replay).

## 5. `dn.queue` and `dn.link` (agent B)

### 5.1 `dn.queue`

`queue.new(deps, opts)`, with `opts`:
- `send(line)`: write one command, CR added by the queue
- `spacing_ms`: default 100, minimum 50
- `power_pause_ms`: default 1000
- `input_pause_ms`: default 1000

Methods:
- `:push(cmd, meta)` with `meta = {key=<coalescing key or nil>, kind="power"|"input"|"volume"|"query"|"set"}`. A push whose `key` matches a waiting entry **replaces** it in place (coalescing: D5).
- `:clear()` drops waiting entries (on link loss).
- `:pause(ms)` and `:size()`.

Timing:
- The first command goes out at once if the queue was idle for ≥ `spacing_ms`.
- After a command of kind `power` whose text ends in `ON`, the next waits `power_pause_ms`. After kind `input`, the next waits `input_pause_ms`.
- The queue never sends while `opts.can_send()` returns false (link not connected).

### 5.2 `dn.link`

`link.new(deps, net, handlers)`:
- `net`: `connect()`, `disconnect()`, `send(data)` (production: `C4:NetConnect(6001, 23)`, `C4:NetDisconnect(6001, 23)`, `C4:SendToNetwork(6001, 23, data)`, API `32_serial_network_device/_23`, `_24`, `_20`)
- `handlers`: `on_state(state, detail)`, `on_line(line)`, `on_connected()`

Inputs from the driver:
- `:status(online)`: from `OnConnectionStatusChanged`, `"ONLINE"`/`"OFFLINE"`
- `:data(chunk)`: from `ReceivedFromNetwork`; the link owns a `dn.parser` and calls `on_line` for each line

Other methods: `:start()`, `:stop()`, `:send(line)` (used by the queue), `:state()`.

States: `idle`, `connecting`, `connected`, `lost`, `refused`, `stopped`.

| Rule | Value (D6) |
|---|---|
| Heartbeat | after 30 000 ms with no line received, send `PW?`. Any line received resets the silence timer. |
| Lost | 2 heartbeats unanswered (heartbeats at 30 s and 60 s of silence, lost at 90 s) → disconnect, state `lost`, schedule reconnect |
| Connect timeout | `connecting` for 10 000 ms without ONLINE → `lost`, backoff |
| Refused | ONLINE then OFFLINE within 3 000 ms with no line received, twice in a row → state `refused` (detail "another client may hold the receiver"), backoff jumps to 60 000 ms |
| Backoff | 5 000, 10 000, 20 000, 40 000, 60 000 ms (stays at 60 000); reset to 5 000 after 60 s connected |
| on_connected | once per ONLINE after the first line is received (the receiver is really talking) or after 1 000 ms connected, whichever comes first |

## 6. Fakes (agent C)

`tests/helpers/fake_c4.lua`, extended (keep its `install`/`uninstall` API and the existing spec passing):
- Virtual clock: `fake.clock` with `:advance(ms)` running due timers in time order.
- `C4:SetTimer(ms, fn, repeat)` returning a handle with `:Cancel()`; `C4:GetTime()`.
- `C4:CreateNetworkConnection`, `C4:NetConnect`, `C4:NetDisconnect`, `C4:SendToNetwork` recorded in `fake.sent` and routed to an attached fake receiver.
- `C4:UpdateProperty`, `C4:GetDriverConfigInfo`, `C4:SendToProxy` (recorded), `C4:FireEvent`/`C4:SetVariable` (recorded), plus `fake.deps()` returning a `deps` table (§1) on the virtual clock.

`tests/helpers/fake_receiver.lua`, a model of the AVR-X2600H wire behaviour (INV §2, §4-§10; edge cases R1-R43) on the same clock:
- `fake_receiver.new(clock, opts)` with options: `network_control` (default true), `power` ("on" | "standby"), `zone2_available`, `speakers` (list of channels), `max_volume`, `answer_delay_ms` (default 30).
- It answers `?` queries with the current state (`CV?` lists `speakers` then `CVEND`).
- It applies sets and echoes them as events, after `answer_delay_ms`.
- An `SI` change emits the `SI` event, then a burst of `CV…` lines and a double `MS` (old, then new).
- Settings marked greyed (`opts.greyed = {"BAS"}`) are silently ignored.
- In standby with `network_control=false` it ignores everything. In standby with it on, `PWON`/`ZMON` take `boot_ms` (default 1500) before answers start.
- Fault hooks: `:drop()` (OFFLINE), `:go_silent()`, `:refuse_next(n)` (ONLINE then OFFLINE), `:emit(line)`, `:front_panel(cmd)` (a change not caused by the driver).
- It is attached to the fake runtime as the peer of binding 6001 port 23.

## 7. `dn.session` (coordinator)

Wires link, queue, parser and state. On `on_connected` it runs the D16 read sequence through the queue (kind `query`), with `state` in **silent** mode (changes are recorded, no Control4 notifications) until `CVEND` plus the last answer, or 5 000 ms. It also owns D17: every set registers `{path, expected, deadline=now+5000}`, an echo clears it, and expiry sets "Last Refused".

## 8. Done (each agent)

`luacheck src tests` clean and `busted` green, with specs covering every row of the agent's tables, using the fake clock (no real time waits). Specs are table-driven where the table above is.
