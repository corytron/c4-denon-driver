# Stage 2 contract: receiver proxy, power, volume, inputs (#15)

Status: **contract**, 2026-12-08, branch `feature/stage2-15`. It implements [`design.md`](design.md) D1, D3, D4, D13, D14, D21, D22, D24 and D26 (selection only) on top of the session layer ([`session-design.md`](session-design.md)). The tuner's behaviour, surround and the §7 Programming surface are stage 3.

Conventions:
- Lua 5.1, tabs, `.luacheckrc`, busted under `tests/spec/`, modules `dn.*` under `src/realavr_x2600h/`.
- Dependencies are injected (`deps` of session-design §1). The only module that calls `C4` is `driver.lua`/`dn/runtime.lua`, so the modules below get a `notify` function instead.

Sources:
- the receiver proxy protocol: `~/c4-tools/reference/docs-driverworks-proxyprotocol/source/includes/19_receiver_capabilities`, `20_receiver_protocol_notifications`, `21_receiver_proxy_commands`, and `116_proxy_and_protocol_best_practices/_1`, `_2`, `_4`;
- our VIZIO driver's proxy module `~/projects/c4-vizio-e65-e1/src/vizio_e65_e1/vz/tvproxy.lua`, which carries lessons learned on hardware about how proxies take notifications.

## 1. Connections and proxies (D1, D21: final at 1.0)

Sources are the receiver's **source functions** (what `SI` selects), not back-panel jacks: Input Assign on the receiver maps jacks to functions. The names are the receiver's default names (probe 2026-12-08).

| # | Source | SI code | Video in (HDMI) | Audio in |
|---|---|---|---|---|
| 1 | CBL/SAT | `SAT/CBL` | 1001 | 3001 |
| 2 | DVD | `DVD` | 1002 | 3002 |
| 3 | Blu-ray | `BD` | 1003 | 3003 |
| 4 | Game | `GAME` | 1004 | 3004 |
| 5 | Media Player | `MPLAY` | 1005 | 3005 |
| 6 | AUX1 | `AUX1` | 1006 | 3006 |
| 7 | AUX2 | `AUX2` | 1007 | 3007 |
| 8 | TV Audio | `TV` | 1008 | 3008 |
| 9 | CD | `CD` | 1009 | 3009 |
| 10 | Phono | `PHONO` | | 3010 |
| 11 | Tuner | `TUNER` | | 3011 (internal: bound from 4011) |
| 12 | HEOS Music | `NET` | | 3012 (internal: bound from 4012) |
| 13 | Bluetooth | `BT` | | 3013 (internal: bound from 4013) |

The other connections:
- **Outputs:** 4000 "Main Zone Out" (SPEAKER), 4001 "Zone 2 Out" (STEREO, SPEAKER), 2000 "HDMI Monitor Out" (HDMI). The receiver's second HDMI output mirrors the first, so it is never modelled (decided in #17: a mirror has nothing of its own to route).
- **Rooms:** 7000 "Main Zone" (AUDIO_SELECTION, AUDIO_VOLUME, VIDEO_SELECTION) and 7001 "Zone 2" (AUDIO_SELECTION, AUDIO_VOLUME). The id 7000 keeps Composer's auto-binding (best practice `_2`).
- **Tuner (5002):** 3020 "AM Antenna" (RF_AM), 3021 "FM Antenna" (RF_FM), 4011 "Tuner Out" (STEREO).
- **Media players:** 4012 "HEOS Music Out" (STEREO, proxy 5003) and 4013 "Bluetooth Out" (STEREO, proxy 5004).
- **Network:** 6001 (stage 1).
- **Proxies:** 5001 `receiver` "RealAVR X2600H", 5002 `tuner`, 5003 `media_player` "HEOS Music", 5004 `media_player` "Bluetooth".

Each connection carries `proxybindingid` for its proxy. The internal bindings 4011→3011, 4012→3012 and 4013→3013 are made by the dealer, as the Documentation tab says; the driver never binds by itself.

**Zone from an output id:** `z = tonumber(OUTPUT) % 1000` (0 = main, 1 = Zone 2). A missing or other value means main.

**Source from an input id:** `n = tonumber(INPUT) % 1000`, the row of the table above. An unknown id is logged and ignored.

## 2. `dn.volume` (agent A)

Pure functions; no deps.

| Function | Meaning |
|---|---|
| `cap_half(max_db, mvmax)` | The effective maximum in half-steps (D14): `min((max_db + 80) * 2, mvmax * 2)`, then clamped to 0…196. `max_db` is the property (default 0). `mvmax` is the receiver's `volume_max` in receiver units, or nil when unknown (then only the property limits). |
| `level_to_half(level, cap)` | The stock driver's scale (#18): `min(round(level) * 2, cap)`, with level clamped to 0…98 (level N is `MV` N) |
| `half_to_level(half, cap)` | `floor(half / 2)` (the whole-dB `MV` number), 98 and above → 100; `cap` is not used |
| `to_half(mv)` / `from_half(half)` | receiver units ↔ half-steps (`45.5` ↔ `91`) |
| `text(half)` | `MV` argument: even → `%02d` of half/2; odd → `%03d` of (half−1)/2×10+5 (`91` → `455`) |
| `step(half, step_db, dir, cap)` | `half + dir * step_db * 2`, clamped to 0…cap |

Round trip: `half_to_level(level_to_half(L, cap), cap)` is `min(L, 98, floor(cap / 2))`, with 98 shown as 100. The spec proves it for every cap 0…196.

## 3. `dn.inputs` (agent A)

- `inputs.SOURCES`: the §1 table as `{n, name, code, video, audio}`.
- `inputs.by_binding(id)` → source or nil; it accepts video or audio ids.
- `inputs.by_code(code)` → source or nil.
- `inputs.command(zone, source)` → `"SI" .. code` for main or `"Z2" .. code` for zone2.
- `inputs.resolve(code, last)`: what the receiver's report means, where `last` is the source the driver itself last selected in that zone (or nil):
  - `NET` with `last` HEOS Music or Bluetooth → `last`;
  - `BT` → Bluetooth;
  - `NET` otherwise → nil (shown as "Network" in stage 3; R37: Bluetooth may also report `NET`);
  - any other code → `by_code`.
- `inputs.notifications(zone, source)` → the INPUT_OUTPUT_CHANGED params to send:
  - main: `{INPUT=audio, OUTPUT=4000}` then, for a source with video, `{INPUT=video, OUTPUT=2000}`;
  - zone2: `{INPUT=audio, OUTPUT=4001}`.

## 4. `dn.avproxy` (agent B)

`avproxy.new(deps, session, notify, props)`:
- `notify(binding, command, params)` is `C4:SendToProxy`;
- `props()` returns `{max_db, enforce_max, step_main, step_z2, standby_all_off}`, read fresh on every use.

Methods, called by `driver.lua`:
- `:command(binding, cmd, params)` from `ReceivedFromProxy`;
- `:on_change(path, value)` and `:on_probe_done()`, the session hooks;
- `:on_connection(state)`;
- `:stop()` cancels its timers.

### 4.1 Commands on binding 5001

| Command | Action |
|---|---|
| `ON`, `OFF` | logged and ignored (D24) |
| `CONNECT_OUTPUT` | zone z (§1). If `zone.power` ≠ "on": `session:set("ZMON"|"Z2ON", {kind="power", key="P"..z, name="Main Power"|"Zone 2 Power"}, "main.power"|"zone2.power", "on")` and remember `own_on[z] = now`. |
| `DISCONNECT_OUTPUT` | Withdraw the zone's waiting `SI`, `V` and `M` entries (`session:drop`), `session:set("ZMOFF"|"Z2OFF", …, "off")`, then forget `own_on[z]`, ramps and held commands in z. If `standby_all_off` and the other zone's power is "off": `session:send("PWSTANDBY", {kind="power", key="PW"})` (D22). The driver never sends `PWSTANDBY` while the other zone is on or not yet known (K17): right after a connect the read may not have reported it. |
| `SET_INPUT` | source from `INPUT` (§1), zone from `OUTPUT`. `last[z] = source`; `session:set(inputs.command(z, source), {kind="input", key="SI"..z, name="Input"}, "main.input"|"zone2.input", source.code)`. Bluetooth's echo may be `NET` (R37): the D17 expectation for Bluetooth is `"BT"`, and an echo of `NET` within the deadline also counts (`session:set` takes `expected` as a table of allowed values; agent B extends `dn.session` for this, with a spec). |
| `SET_VOLUME_LEVEL` | `half = level_to_half(LEVEL, cap)`; `session:set(prefix .. text(half), {kind="volume", key="V"..z, name="Volume"}, zone volume path, from_half(half))`. The prefix is `MV` for main and `Z2` for zone2. |
| `PULSE_VOL_UP` / `_DOWN` | from the **target** `tgt[z]` (the last value asked for while a set is pending, else the state), `step(tgt, step_db, ±1, cap)`, then sent as above. `step_db` is `step_main` (0.5/1/2) or `step_z2` (1/2). A step that changes nothing sends nothing. |
| `START_VOL_UP` / `_DOWN` | the same step at once, then every 250 ms until `STOP_VOL_*`, the cap or 0, `DISCONNECT_OUTPUT` of z, or link loss. A second START replaces the first. |
| `STOP_VOL_UP` / `_DOWN` | stops the ramp of z |
| `MUTE_ON` / `MUTE_OFF` | `session:set("MUON"|"MUOFF"` or `"Z2MUON"|"Z2MUOFF", {kind="set", key="M"..z, name="Mute"}, zone mute path, true/false)` |
| `MUTE_TOGGLE` | from the state; refused (logged, nothing sent) while unknown |
| anything else | logged at debug |

Commands on 5002, 5003 and 5004 are logged at debug and ignored in stage 2. A room selecting HEOS Music or Bluetooth reaches the receiver as `SET_INPUT` with 3012 or 3013.

The cap is `cap_half(max_db, state volume_max)` for main. Zone 2 uses the same `max_db`, with `mvmax` nil (the receiver's limit applies to main; R21).

### 4.2 From the receiver to the proxy (D3: only what the receiver said)

| State change (not silent) | Notification |
|---|---|
| `main.volume`, `zone2.volume` | `VOLUME_LEVEL_CHANGED {LEVEL = half_to_level(to_half(v), cap), OUTPUT = 4000 + z}` |
| `main.mute`, `zone2.mute` | `MUTE_CHANGED {MUTE = "True"|"False", OUTPUT = 4000 + z}` |
| `main.input`, `zone2.input` | `inputs.resolve(code, last[z])`; if a source: each of `inputs.notifications(z, source)` as `INPUT_OUTPUT_CHANGED` |
| `main.power` | `ON` when "on", `OFF` when "off" (params `{}`) |
| `main.volume_max` (MVMAX) | re-send the main `VOLUME_LEVEL_CHANGED` with the new cap |

After `on_probe_done` the whole set is sent once from the state (main and zone2 power, volume, mute and input), so the proxy starts right after every connect: the connect read itself is silent (K30).

### 4.3 Rules that act by themselves

- **D13 retry.** If `zone.power` changes to "off" less than 15 000 ms after `own_on[z]`, send the same ON once more and clear `own_on[z]`. No other power correction exists.
- **I4 reselect.** If `zone.input` changes to a source other than `last[z]` less than 15 000 ms after `own_on[z]`, and `last[z]` was asked after or with that ON, select `last[z]` once more. A change later than that is a person's choice and is left alone.
- **D14 enforce.** With `enforce_max`, when `main.volume` reports above the cap, send the cap value once and log at info. Allow one enforcement per 2 000 ms, so a receiver that refuses cannot cause a loop.

Every timer is created through `deps.after`. Nothing acts while the link is not connected; `on_connection` to a non-connected state clears ramps and retries.

### 4.4 Choices made in the build (agent B, accepted)

- **Holding commands while a zone boots.** Input, level and mute for a zone that is not on yet are held (the newest of each) until the receiver reports that zone on. A held command goes out at most 15 s after it was asked: the deadline is set by the first held command, and neither `CONNECT_OUTPUT` nor the D13 retry extends it. At the deadline the hold is released if the state already shows the zone on (the silent connect read reported it), else dropped. The same command sent directly later (the zone came on during the read) replaces the held one. Room off, link loss and `stop()` drop them. The receiver ignores commands while it boots (R5). The stock driver does the same for a pending input.
- **Our OFF.** Only an "off" report answers our own OFF; a late report of an earlier ON leaves it pending, so the next `CONNECT_OUTPUT` turns the zone on.
- **Max Volume.** A change of `Max Volume (dB)` or `Enforce Max Volume` calls `refresh()`: both zones' levels are sent again with the new cap, a waiting volume above the new cap is replaced by the cap, and main above it is enforced (D14). A level set before the receiver's MVMAX is known maps against the property alone; the receiver clamps it, and the level it reports is what the room shows.
- **D13 retry.** The ON is marked as retried rather than cleared, so the I4 window stays open after the retry. An input held when the ON goes out counts as asked with it.
- **D22.** No standby while our own ON for the other zone is still unanswered. `CONNECT_OUTPUT` sends ON even when our own OFF is not yet answered.
- **Snapshot.** The snapshot after the connect read sends no Zone 2 power notification, because the proxy has none for it.
- **Last selection.** The last selection (used to tell Bluetooth from HEOS) is forgotten on link loss and when the input is changed elsewhere.
- **Review of #16 (fixed):**
  - `CONNECT_OUTPUT` withdraws a waiting `PWSTANDBY` (`session:drop`), so a quick re-on is never followed by standby.
  - Zone 2 volume goes out in whole dB only (`Z2<nn>`, inventory §5).
  - A `DISCONNECT_OUTPUT` of the video output (2000) does not switch zone power: only 4000/4001 do.
  - A ramp whose STOP never arrives ends after 10 s.
- **#18.** `refresh()` re-clamps the last volume queued (`asked`), not the target: the echo of an earlier identical write clears the target while a repeat still waits (avrsim, one over_cap in 10⁶).

## 5. Properties and actions (coordinator, driver.xml)

New properties:
- `Max Volume (dB)`: RANGED_INTEGER −40…18, default 0;
- `Enforce Max Volume`: Off/On, default On;
- `Volume Step Main (dB)`: 0.5/1/2, default 1;
- `Volume Step Zone 2 (dB)`: 1/2, default 1;
- `Standby When All Zones Are Off`: Off/On, default Off.

New actions: `Reconnect` and `Receiver Standby` (sends `PWSTANDBY`).

Capabilities on the receiver proxy:
- `audio_consumer_count` 13, `audio_provider_count` 2, `video_consumer_count` 9, `video_provider_count` 1;
- `can_switch` true, `can_switch_separately` false;
- `has_discrete_volume_control`, `has_up_down_volume_control`, `has_discrete_mute_control` and `has_toggle_mute_control` true;
- `has_discrete_bass_control`, treble, balance and loudness false (stage 3 decides tone);
- `throttled_vol_ms_rate` 250.

## 6. Done (each agent)

- `luacheck src tests` is clean and `busted` is green.
- The specs cover every row of the agent's tables. They are table-driven where a table exists and use the virtual clock only.
- Agent B's specs run end to end through `dn.session` with `tests/helpers/fake_c4.lua` and `tests/helpers/fake_receiver.lua`.

## 7. Compared with the stock Denon driver (coordinator, clean room)

This comparison follows the rule that the stock driver is consulted every time. It is described in our own words; nothing of its code is copied.

| Area | Stock driver | RealAVR | Decision |
|---|---|---|---|
| Volume scale | Level is the receiver's `MV` number one to one (whole dB only): 80 % = 0 dB, 100 % = +18 dB. The half-dB digit is dropped. | The same scale (owner, 2026-12-09, #18), with Max Volume (default 0 dB) bounding what is sent | **Same**, plus the cap. Programming keeps its meaning at the cut-over; a level above 80 now stops at the default 0 dB cap. |
| Volume pulses and ramps | The receiver's own `MVUP`/`MVDOWN` (0.5 dB a step) | Absolute steps of the "Volume Step" property (default 1 dB) from the last target | Departure (D4): an absolute step coalesces and cannot overshoot the cap |
| Bluetooth reported as `NET` | Read as Bluetooth when the last selection was Bluetooth | The same (`inputs.resolve`) | Kept |
| Input after a power-on | When a selection waits on a power-on and the receiver comes up on another input, it selects the asked one again, once | I4: once, within 15 s of our own ON | Kept, with a time bound |
| Same input selected twice | Sent again | Sent again (`session:set` coalesces only while waiting) | Kept |
| Plain `ON`/`OFF` | Ignored | Ignored (D24) | Kept |
| Missing `OUTPUT` | Main zone | Main zone | Kept |
| Max volume | None | The D14 cap and enforcement | Addition |
| Disconnect of the video output | Turns the main zone off (any output id maps to its zone) | Only the audio outputs 4000/4001 switch zone power | **Departure**: a video path torn down alone (Watch, then Listen) must not silence the room. Hardware check 12 confirms what Director sends. |
