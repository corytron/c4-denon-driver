# Front panel follows the room's light: design contract (#25)

Status: **built**, 2026-12-09, branch `feature/ambient-panel-25`. Conventions as in [`stage3-design.md`](stage3-design.md). Built inline by the coordinator: one module, `dn/ambient.lua`, plus wiring.

The owner's request: optionally, the receiver's front-panel dimmer follows the ambient light reading of a Control4 wall dimmer or switch in the same room. It uses the three lit levels, Bright, Dim and Dark, matched across the range of readings that room sees.

Owner's decisions, recorded on #25 on 2026-12-09:
- **Mapping:** learn the room's own range.
- **Manual change:** pauses following until the receiver next powers on.

## 1. The route (measured, not documented)

The SDK names no ambient light data. The route was measured on this house (OS 3.4.3, a C4-KD120 keypad dimmer, firmware 5.1.1) by the owner's Modern Forms driver. Sources: that project's `docs/ambient-pause-design.md`, AP1 to AP5 and AP-D20. The Hue sync box uses it too: `src/hue_syncbox/syncbox/ambient.lua`, and `docs/syncbox-restore-design.md` DD24.

- **AL1 The connection:** (the house's Master Bedroom has a `combo_dimmer` and two `switch_gen3`; each declares Source 202 and Follower 401, class `AMBIENT_LEVEL`, and none publishes an ambient variable)
  - Consumer connection **6002**, "Ambient Light Level (Follower)", type 1, class `AMBIENT_LEVEL`.
  - The dealer binds it in Connections to a wall device's **Ambient Light Level (Source)** output. On a keypad dimmer that is binding 400.
  - It takes one source. It is a connection, not a capability, so adding it needs no controller reboot.
- **AL2 Readings:**
  - They arrive in `ExecuteCommand` as `AMBIENT_LIGHT_LEVEL`, with string parameters `GROUP` (the device id), `LEVEL` (0 to 255, the device's own scale, not lux) and `TARGET` (unused).
  - The device sends on change only. Silence is a steady room.
  - `OnBindingChanged` (API `22_miscellaneous/_23`) reports the bind and the unbind.
- **AL3 What counts:**
  - A `LEVEL` that is a whole number from 0 to 255.
  - A `GROUP` that equals the bound device. `ExecuteCommand` is open to any driver, so a missing, overlong (more than 32 characters) or foreign `GROUP` is ignored. Nothing counts while nothing is bound.
  - The first reading within **5 s** of a bind is ignored, because it reads 0 (AP3).
- **AL4 The re-bind (AP-D20):**
  - After a driver start the device sends nothing more, even though the binding is still listed.
  - So **30 s after late init**, if Director still reports a provider on 6002 (`C4:GetBoundProviderDevice`, API `32_serial_network_device/_4`), the driver unbinds and binds the same device again (`C4:Unbind`, `C4:Bind`, API `9_helper/_19` and `_1`).
  - It uses only the output that the last `OnBindingChanged` reported for that device, persisted. The Source output's id differs by model: 400 measured on a C4-KD120 (Modern Forms), and 202 declared in the c4i of `combo_dimmer` and `switch_gen3`. That was read from the house's Composer on 2026-12-09, #25. So no output is guessed. With none recorded (bound before this driver saw the bind), there is no re-bind, and Room Light asks for the sensor to be connected again once in Connections.
  - It never binds a device the dealer did not bind.

## 2. From a reading to a level

- **AL5 The learned range:**
  - Each reading `x` becomes `y = log2(1 + x)`. Light is perceived logarithmically, and the measured night range of 3 to 14 would otherwise all fall into one third.
  - The driver keeps the **minimum and maximum `y` of each day** (UTC day of `C4:GetTime`) for the **last 7 days**, persisted as one table. Older days are dropped.
  - `lo` and `hi` are the extremes over those days.
- **AL6 Learning:** while `hi - lo < 2` (the room has not yet spanned a factor of 4), the verdict is "learning" and the panel is left alone.
- **AL7 Thirds with hysteresis:**
  - The boundaries are `b1 = lo + span/3` and `b2 = lo + 2*span/3`, where `span = hi - lo`.
  - The verdict is Dark below `b1`, Dim between `b1` and `b2`, and Bright at or above `b2`.
  - It changes only when `y` passes a boundary by `span/12` (hysteresis). With no earlier verdict, the plain thirds apply.
- **AL8 Age:**
  - A Dim or Dark verdict is trusted for **6 h** from the reading behind it. After that the verdict is Bright. This answers the night reading that outlives the night (Modern Forms #233, Hue DIM_TRUST_S).
  - A Bright verdict holds until the next reading.
  - Nothing else ages: there is no staleness rule for a steady room.
- **AL9 Off is never chosen automatically.**

## 3. When it acts

- **AL10 Property** "Panel Follows Room Light" (Off/On, default **Off**). Off: nothing is sent, but readings still feed the range.
- **AL11 Read-only property** "Room Light". It shows one of:
  - `Not bound`;
  - `Waiting for a reading`;
  - `<level> (learning)`;
  - `<level>: Bright|Dim|Dark`;
  - any of these with `, paused (manual change)`.
- **AL12 It sends** `DIM BRI`, `DIM DIM` or `DIM DAR`, as a set that waits for its echo at `settings.DIM` with key `DIM` (shared with the Dimmer Programming command). It sends only when all of these hold:
  - the property is On;
  - it is not paused;
  - the link is connected;
  - the receiver is on (`unit.power` on);
  - the identity gate is open (stage3b-design 2);
  - the verdict is known;
  - the verdict differs from the receiver's reported `settings.DIM`.
- **AL13 When it checks:**
  - after a verdict change, including the 6 h age-out;
  - after the connect read ends;
  - after `unit.power` turns on;
  - after the property turns On.
- **AL14 Manual change (owner's decision):**
  - A reported `settings.DIM` that differs from the last value this module sent means a manual change: remote, front panel, the Dimmer Programming command, or another app. Following then **pauses until `unit.power` next turns on**.
  - Reports within **5 s** of that power-on do not count.
  - The silent connect read reports nothing as a change (session-design 4), so it never pauses.
  - Turning the property Off and On again also clears the pause.
  - **Review fixes (#26):**
    - A report of any value this module sent in the last **10 s** is its own echo, even when it arrives late or out of order.
    - The first `DIM` value the module ever sees is no change.
    - Its sets use the queue key `ambient:DIM`, so a waiting Dimmer Programming command is never replaced.
  - A manual change made while the link was down is not seen. The next connect read applies the verdict over it.
- **AL13 addendum:** Confirm New Receiver also triggers a check. When the gate opens during a connect read, the check at the end of that read covers it.
- **AL15 Nothing about a reading is persisted.** After a driver start the verdict is unknown until the next reading, and the panel is left alone. The range (AL5) and the source output (AL4) are persisted.

## 4. Pieces

- `dn/ambient.lua`, new. `ambient.new(deps, io)`.
  - `deps` is `{now, after, log}`.
  - `io` holds: `session()` (the current session or nil); `blocked()`; `store` (`{get, set}`); `show(status)`; `bound_provider()`; `bind(provider, output)`; `unbind()`; `enabled()`.
  - Methods:
    - `:binding(bound, device, output)`
    - `:command(params)`, which returns true when it handled the command;
    - `:late_init()`
    - `:on_change(path, value)`
    - `:on_probe_done()`
    - `:set_enabled()`
    - `:stop()`
- `driver.lua`:
  - creates it in `OnDriverInit` (driver-lifetime);
  - routes `ExecuteCommand("AMBIENT_LIGHT_LEVEL")` to it, before the identity gate (a reading is input, not control);
  - routes `OnBindingChanged` for 6002, `on_change`, `on_probe_done` and the property;
  - calls `late_init` in `OnDriverLateInit`.
- `driver.xml`: connection 6002 and the two properties.
- **Specs:** every AL rule, plus end-to-end runs through `driver.lua` and the fake runtime (fake `GetBoundProviderDevice`, `Bind`, `Unbind`).
- **avrsim:** not affected. The module is outside the session and proxy modules, and it only adds `DIM` sets, which the sim does not model.

## 5. Compared with the stock Denon driver

| Area | Stock driver | RealAVR |
|---|---|---|
| Panel dimmer | four discrete commands, no automation | the same commands, plus optional following of a room's ambient light |
| Ambient light | none | measured `AMBIENT_LEVEL` route, with the safeguards of AL3 and AL4 |

## 6. Departures and checks

- **Departure:** the route is undocumented (AL1, AL2). It is optional, and unbound it changes nothing.
- **Hardware check C12:**
  - Bind a wall device's Ambient Light Level (Source) to RealAVR and turn following On.
  - Cover and uncover the sensor: does the panel step through Dark, Dim and Bright once the range is learned?
  - After a driver update, does the re-bind bring readings back?
