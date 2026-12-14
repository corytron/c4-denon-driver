# Review: stock parity fixes PF1-PF13 (commit 50c5e60, #49-#56)

Scope: `git show HEAD` on `feature/stock-parity-49-56`, read-only, against `docs/parity-fixes-design.md`.
`tests/fixtures/avrsim_cases.lua` skipped (generated). `busted tests`: 1351 successes, 0 failures, 0 errors.
Clean room kept (nothing under `local/`, no `behaviour-spec.md`).

Totals: 0 blockers, 1 major, 5 minor, 4 nits.

## Checked and found sound

- **#47 input after power-on.** The gap comes from the last command sent (`queue.lua:84-118`), and `ON` still sets
  `last_kind = "power"`. The after-ON reads (`avproxy.lua:228`) are `low`, so they queue behind a held or direct input
  (`queue.lua:143-155`), and they are gated by the ON's own 4 s gap, so no read can go out inside the power pause and
  shorten it. `repeat_input` only changes what the input command owes the next command, not what it waits for.
  `_release_hold` pushes the input before `_read_after_on` runs (`avproxy.lua:744-747`).
- **Double ON/OFF to the proxy.** `_proxy_power` dedupes on `last_power` (`avproxy.lua:717`), and `on_change` fires only on
  a changed value (`state.lua:21`, `session.lua:216`). PWON then ZMON gives one ON, and a heartbeat's unchanged PWON gives none.
  `last_power` is cleared on link loss and by `_notify_power`.
- **Heartbeat timing.** `link.lua:100-119`: polls at 5, 10, 15, 20 and 25 s of silence, and the link is lost at the sixth
  fire (30 s). Any received line re-arms it. `Link:stop` and `_fail` clear every timer, including `reconnect` and `silence`.
- **`set_timing`** (`queue.lua:186`) cancels the running timer and `_pump` recomputes from `last_at + gap(last_kind)`, so a
  wait in progress takes the new value.
- **MN*/NS9* gating.** The connected check is global (`avproxy.lua:655`), and the transport keys also need the right source.
- **Debug timer.** The closure's `cancel()` matches `runtime.lua`; `UpdateProperty` does not re-enter `OnPropertyChanged`.
- **PF1 first-command-after-idle** (`queue.lua:135-142`) is guarded by `ready_at <= now`, so it cannot shorten an owed
  power, input or band pause.

## Findings

### M1 (major) PF3 trusts a stale input state, so the next command after a power-on goes out 1 s early

`session.lua:236-250` marks an input `repeat_input` when `echoes(expected, state:get(path))` is true, with no check that
the state is current. While the receiver is in standby or the zone is off, `main.input` is whatever it was last time:
the standby receiver does not answer `SI?`, which is why PF9 added reads after an ON.

Scenario: the receiver is in standby with stale `main.input = SAT`. Director sends CONNECT_OUTPUT then SET_INPUT SAT.
The input is held, then released by the ZMON echo (`avproxy.lua:744`, `_release_hold` then `_select`), and the state still says SAT, so the
command carries `repeat_input` and owes only the 250 ms spacing. The receiver actually comes up on its power-on or last
input (edge-cases R8, the I4 case). The real input switch starts at `ON + 4 s`, and the held volume or mute that follows
(`_release_hold` pushes `_set_volume` and `_set_mute` straight after) goes out 250 ms later instead of 1250 ms. That is
the dropped-command-during-input-switch problem the input pause exists for (#47 family). The unit is up, so Zone 2
being on does not help.

Fix: make the repeat shortcut conditional on a current state. Either `_select` passes `meta.fresh = false` for held and
released inputs (the zone has not been read since power-up), or the session requires that the zone's input was reported
(or the zone's ON seen) after the last power-on. The simplest is no `repeat_input` for the input released by a hold.

### m1 (minor) MN* and NS9* keys are unkeyed and unbounded

`avproxy.lua:577` and `:620` push `{ kind = "menu" }` with no `key`. A held UP/DOWN key (Control4 repeats
presses) adds one queue entry per press, drained at one per spacing (4/s), so a hold of a few seconds keeps the receiver
moving the cursor for a similar time after release, with the heartbeat queued behind all of them (non-low entries go ahead
of low ones but not ahead of each other, `queue.lua:146-153`). The receiver does not flood (the spacing holds), but the
queue can lag. Fix: give the cursor keys `key = "menu:" .. wire` so a repeat coalesces, or cap queued menu entries.

### m2 (minor) The main zone's stale power can still decide the proxy state in standby

`avproxy.lua:699-712`: the unit-standby fallback applies only when `main.power == nil`. If the receiver goes to standby
without a ZMOFF (`edge-cases-receiver.md` R3 marks the zone events after PWSTANDBY ASSUMED), `main.power` stays "on" and
the end of the next connect read sends ON for a standby unit. `tuner.lua:298-309` (`_follow_input`) has the same
dependence: it does not read `unit.power`, so the tuner proxy would stay ON through a standby. The opposite case:
`_unit_power_changed("on")` sends ON for a PWON that has no ZMON behind it (R4: Zone-2-only wake), so the receiver proxy
reads ON with the main zone off. The contract chose this on purpose (PF9), so this is a note, not a request to change it.
Fix if wanted: let a standby unit override a stale main zone in both places.

### m3 (minor) A ramp can run past STOP when Command Spacing is longer than the ramp rate

`avproxy.lua:362-387` plus `_base` (`:322`): each tick moves the target (`tgt`, up to 2 dB at low volume) and the queue
coalesces V0 to the latest target (`queue.lua:126-131`). At the defaults (250 and 250) the target leads the wire by one
tick. With Command Spacing 1000 and ramp 250, the target leads by four ticks (up to 8 dB below MV 40) when the button
is released, and the queued absolute `MV` still goes out after STOP. Capped by Max Volume and the 30 s guard, but a
stated range (spacing to 2500, ramp to 50) allows it. Fix: on STOP, drop the queued `V<z>` and re-send the last volume
that was actually written, or clamp the tick step by the spacing.

### m4 (minor) The heartbeat counter counts pushes, not sends

`link.lua:111-117` increments `unanswered` before `handlers.heartbeat`, which pushes with `key = "heartbeat"`
(`session.lua:181`); a heartbeat still waiting in the queue is replaced, not added. While the queue is held (Power On
Pause up to 25000 ms, a band pause, a deep menu backlog from m1) five pushes can accumulate with none ever written, and
the link is declared lost at 30 s with only a few seconds of real silence after the first write. At the default 4 s
pause it cannot happen. Fix: count a heartbeat only when the queue writes it, or arm the silence timer from the send.

### m5 (minor) Reconnect every 5 s, also when refused

`link.lua:90-98`. By contract (PF4), but a receiver that closes a second client immediately (the `refused` case)
is now connected to every 5 s instead of every 60 s, and if the other client reconnects as quickly the two may take the
slot from each other in turn. The SDDP retry stays immediate. Record this beside D6 as a known cost and watch for it on
hardware, rather than treating it as a defect.

### n1 (nit) A queue wait while the link is down uses the new spacing, up to 2.5 s

`queue.lua:88-94` re-arms with `self.spacing`, and nothing calls `kick()` when the link comes up. With the range now to
2500 ms a command queued during `connecting` can wait up to 2.5 s longer. At the 250 ms default it is invisible.

### n2 (nit) The read after a PWON and the after-ON reads duplicate

`session.lua:277` (`reread()` on `unit.power` turning on) queues all PROBE entries under `probe:*` keys, and
`avproxy.lua:228` queues `ZM? SI? MV? MU?` under `afteron:*` keys, so the same four queries go out twice, 250 ms apart,
after a power-on. Harmless, background, but the keys could be shared (`probe:ZM?`) so they coalesce.

### n3 (nit) The 90-minute Debug Mode timer

`driver.lua:189-205`: not cancelled in `OnDriverDestroyed` (the timer dies with the driver, so no effect), and a Director
restart with Debug Mode still On restarts the 90 minutes from zero, so it can outlive 90 minutes in total. Same as the
stock driver as far as the contract goes; mention it in the manual if wanted.

### n4 (nit) `_source_current` and a NET report after a front-panel switch

`avproxy.lua:590-603`: with `last[0] = Bluetooth` and the receiver reporting NET after the user switched to HEOS on
the front panel (R37 says NET counts for Bluetooth), `matches` keeps `last`, so 5003 transport keys are dropped and
5004's would still be sent. Edge case, logged at info; only matters if the receiver does report NET for both.
