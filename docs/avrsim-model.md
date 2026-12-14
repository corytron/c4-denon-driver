# avrsim: the model of the receiver session (D12, #12)

Status: **contract**, 2026-12-08, issue #12. Findings are added in §8 as a dated record once it runs.

avrsim is a GPU Monte Carlo of the session layer: `dn.queue`, `dn.link`, `dn.session`, `dn.parser` and `dn.state`, against a modelled receiver and a busy script of Control4 and front-panel actions. It runs millions of timelines on the shared RTX 4080, and the real Lua re-runs any trial to check it.

**GPU first** ([`design.md`](design.md) D12, owner 2026-12-08):
- It is VM-side only, never a driver dependency.
- The GPU is taken only through `gpu_toolkit.gpu.acquire(need_mb)`: ≤12 GiB, turns of ≤~2 min, release between chunks.

## 1. The pieces

| Piece | File | What it does |
|---|---|---|
| Engine | `~/projects/gpu-toolkit/gpu_toolkit/avrsim_engine.c` | Scalar C, one trial per CUDA thread (cupy `RawModule`) or per OpenMP iteration (gcc). It generates the scenario from (seed, trial), runs the world of §3 and a line-by-line transcription of the `dn.*` modules (§4), and judges the invariants (§6). |
| Runner | `~/projects/gpu-toolkit/gpu_toolkit/avrsim.py` | Builds and runs the engine and aggregates the counts. Its parity modes are below. |
| Harness | `tests/helpers/avrsim_harness.lua` (this repo) | Runs one scenario against the **real** `dn.session` (and through it, the real queue, link, parser and state). The world of §3 is written in Lua, the same invariant checks apply, and its output (§5.3) is in the engine's format. |
| Fixture and spec | `tests/fixtures/avrsim_cases.lua`, `tests/spec/avrsim_spec.lua` | The scenarios CI replays on the CPU, each with its expected output. A counterexample a real bug produces stays as a pending spec naming its issue until the fix. |
| Wrapper | `tools/avrsim.sh` (this repo) | Runs the runner with this checkout as `AVR_REPO`. `--write-fixture` rewrites the fixture. |

Runner modes:
- `--trials N --seed S [--device cuda|cpu]` runs the trials and prints a table of counts;
- `--device-parity N` requires the GPU and CPU engines to agree on every trial;
- `--parity N` prints the scenarios in §5.1's format, runs each through the harness (`lua5.1`, in parallel across cores) and requires an **identical** output;
- `--trace T` runs one trial and prints the harness's readable trace;
- `--write-cases FILE --cases K` writes K scenarios plus outputs (hand-picked kinds plus every counterexample kind found) as a Lua fixture.

The runner also checks, as the Xbox room sim does, that the engine's `#define` constants equal the Lua modules' constants (a regex over `src/realavr_x2600h/dn/*.lua`). A drifted constant fails the run.

**Discipline:**
- A counterexample that the real Lua reproduces is a real bug: open an issue and keep it in the fixture.
- A parity mismatch means the engine or the harness is wrong; fix that first.
- **The model follows the driver:** a PR that changes `dn.queue`, `dn.link`, `dn.session`, `dn.parser` or `dn.state` updates the engine, the harness and the fixture in the same PR.

## 2. Time, order and randomness

- **Time:** integer milliseconds from 0. One trial lasts until the script's last action plus 120 000 ms.
- **One scheduler:** a single event queue ordered by (time, sequence). The sequence is a counter incremented each time anything is scheduled: driver timers (`deps.after`), receiver replies, network status deliveries and script actions. Events at the same millisecond therefore run in the order they were scheduled. The engine must schedule in exactly the order the Lua does: the transcription follows the Lua's call order. A cancelled timer is removed (it does not run). `deps.now()` returns the current event's time.
- **Scenario randomness** (the engine only): the scenario (§3.4) is drawn in the engine from a hash of (seed, trial, site) and then printed in full, so the harness never draws it.
- **Runtime randomness** (both): receiver latencies come from one Park-Miller stream, `x = x * 16807 % 2147483647`, seeded from the scenario's `pm_seed` (1…2147483646). This is exact in Lua doubles. `pm(n)` = advance, then `x % n`. Draws happen only where §3 says, in the order the events run.

## 3. The world (engine and harness alike)

### 3.1 The network (binding 6001, port 23)

- `net.connect()` schedules the outcome after `10 + pm(41)` ms:
  - **unreachable** (unit in standby with `nc=0`): nothing at all (the link's own 10 s timeout handles it);
  - **busy** (inside a scenario `busy` window): deliver ONLINE, then OFFLINE 100 ms later;
  - **otherwise:** deliver ONLINE and the receiver is connected.
- `net.disconnect()`: the receiver is disconnected at once, and OFFLINE is delivered 1 ms later.
- **Delivery** goes to whatever session is current at delivery time, as `driver.lua` routes `OnConnectionStatusChanged` and `ReceivedFromNetwork` to its current `session`.
- **Writes:** `net.send(data)` delivers `data` to the receiver at once if it is connected, and otherwise loses it. Every call is logged (§5.3), delivered or not.
- **Drop:** at a scenario `drop` time, a connected receiver disconnects and OFFLINE is delivered 1 ms later.

### 3.2 The receiver

**State:**
- `unit` standby|on; `main` on|off; `z2` on|off; `nc` 0|1 (network control in standby);
- `input`, an index into `INPUTS = {"CD","DVD","BD","TV","SAT/CBL","MPLAY","GAME","NET"}`;
- `vol`, an integer in half-steps 0…196 (`MV` value × 2), with the limit `max_half` = 196;
- `mute` 0|1; `ms` index into `MODES = {"STEREO","DOLBY DIGITAL","DTS SURROUND","MCH STEREO","DIRECT"}`;
- `bas` 44…56 (dB + 50); `dyneq` 0|1;
- the levels `cv[5]` for `SPK = {"FL","FR","C","SW","SL"}`, each 38…62.

**Modes:**
- **booting** until `boot_end`: everything received is ignored;
- **silent**, inside a scenario `silent` window: everything received is ignored, nothing is sent (a hung stack), and the connection stays up;
- **greyed BAS**, a scenario flag: `PSBAS nn` sets are ignored silently.

**Replies:** every line the receiver sends is scheduled as a separate delivery. The first line of an answer goes at `now + 10 + pm(71)`, and each further line of the same answer at the previous one `+ 5 + pm(26)`. Each line is delivered as its own chunk with `\r`.

**Volume text:** `vol` even → two digits `string.format("%02d", vol/2)`; odd → three digits `string.format("%03d", (vol-1)/2*10+5)`.

Received lines are split on `\r`; empty pieces are ignored. Each command, with `unit=on` unless stated:

| Received | Effect | Answer lines |
|---|---|---|
| `PW?` | none | `PWON` or `PWSTANDBY` (answered in standby too if connected) |
| `ZM?` | none | `ZMON`/`ZMOFF` (standby too) |
| `Z2?` | none | `Z2ON`/`Z2OFF` (standby too) |
| `SI?` | | `SI<input>` |
| `MV?` | | `MV<vol text>`, `MVMAX 98` |
| `MU?` | | `MUON`/`MUOFF` |
| `MS?` | | `MS<mode>` |
| `PSBAS ?` | | `PSBAS <bas>` |
| `PSDYNEQ ?` | | `PSDYNEQ ON`/`OFF` |
| `CV?` | | `CV<spk> <cv>` for each of the 5, then `CVEND` |
| any other line ending in `?` (the rest of the D16 read) | | one fixed line from `FIXED` (§3.3) if the query is listed there, else nothing |
| `ZMON`, `PWON` in standby | `unit=on`, `main=on`, `boot_end = now + 500 + pm(501)` (Denon documents 1 s after PWON; the real boot time is hardware check 11) | at `boot_end`: `PWON`, `ZMON` (as one answer, first line at `boot_end`) |
| `ZMON`, `PWON` when on | `main=on` | `ZMON` |
| `Z2ON` | in standby: like `ZMON` but `z2=on` and answers `PWON`, `Z2ON`; on: `z2=on` | `Z2ON` |
| `ZMOFF` | `main=off`; if `z2=off`: `unit=standby` | `ZMOFF`, then `PWSTANDBY` if now standby |
| `Z2OFF` | `z2=off`; if `main=off`: `unit=standby` | `Z2OFF`, then `PWSTANDBY` if now standby |
| `MV<2 or 3 digits>` | `vol` = value in half-steps, clamped to `max_half` | `MV<vol text>` |
| `MUON`/`MUOFF` | `mute` | `MUON`/`MUOFF` |
| `SI<name>` (name in INPUTS) | `old_ms = ms`; `input` = name; `ms` = `INPUT_MODE[input]` | `SI<name>`, the 5 `CV<spk> <cv>`, `MS<MODES[old_ms]>`, `MS<MODES[ms]>` |
| `MS<mode>` (mode in MODES) | `old=ms`; `ms`=mode | `MS<old>`, `MS<new>` |
| `PSBAS nn` (44…56) | unless greyed: `bas=nn` | unless greyed: `PSBAS nn` |
| `PSDYNEQ ON`/`OFF` | `dyneq` | `PSDYNEQ ON`/`OFF` |
| anything else | none | none |

`INPUT_MODE = {CD=1, DVD=2, BD=3, TV=2, SAT/CBL=2, MPLAY=4, GAME=2, NET=1}` (indices into MODES, 1-based).

In standby, only the rows marked "standby too" and the power-on rows act; everything else is ignored. With `main=off` and `unit=on` (Zone 2 alone), every row acts.

### 3.3 FIXED answers for the rest of the D16 read

Every query of `dn.session.PROBE` that §3.2 does not list gets the single line below, while `unit=on`:

`MSQUICK ?`→`MSQUICK0`, `PSTONE CTRL ?`→`PSTONE CTRL OFF`, `PSTRE ?`→`PSTRE 50`, `PSMULTEQ: ?`→`PSMULTEQ:AUDYSSEY`, `PSREFLEV ?`→`PSREFLEV 0`, `PSDYNVOL ?`→`PSDYNVOL OFF`, `PSLOM ?`→`PSLOM OFF`, `PSCINEMA EQ. ?`→`PSCINEMA EQ.OFF`, `PSDRC ?`→`PSDRC AUTO`, `PSRSTR ?`→`PSRSTR OFF`, `PSGEQ ?`→`PSGEQ OFF`, `PSHEQ ?`→`PSHEQ OFF`, `PSDIC ?`→`PSDIC 03`, `PSLFE ?`→`PSLFE 00`, `PSSWR ?`→`PSSWR ON`, `PSSWL ?`→`PSSWL 50`, `PSDELAY ?`→`PSDELAY 000`, `PSDEL ?`→`PSDEL 000`, `SV?`→`SVOFF`, `SD?`→`SDAUTO`, `DC?`→`DCAUTO`, `ECO?`→`ECOAUTO`, `DIM ?`→`DIM BRI`, `SLP?`→`SLPOFF`, `STBY?`→`STBY30M`, `MNZST?`→`MNZST OFF`, `Z2MU?`→`Z2MUOFF`, `Z2SLP?`→`Z2SLPOFF`, `Z2STBY?`→`Z2STBY2H`, `Z2CV?`→`Z2CVFL 50`, `Z2CVFR 50`, `Z2CVEND`.

The runner checks that the FIXED keys plus §3.2's queries equal `PROBE` in `dn/session.lua`. A new probe query fails the run until it is modelled.

### 3.4 The scenario (drawn in the engine; printed for the harness)

Each trial draws:

**The receiver at the start:**
- `unit` standby 40 % / on;
- when on: `main` on 85 %, `z2` on 20 %;
- `nc` 1 85 %;
- `input`, `vol` (0…160 half-steps), `mute` 20 %, `ms` from its input, `bas` 44…56, `dyneq`, and each `cv` 44…56;
- `greyed_bas` 5 %.

**The driver:**
- `spacing` 100 (70 %), 50, 200 or 500 ms;
- `input_pause` 1000 (80 %) or 0, 500, 2000.

**Faults:**
- 15 %: 1…3 `silent` windows (start, length 200…150 000 ms);
- 10 %: one `drop` time;
- 8 %: one `busy` window (5 000…120 000 ms).

Fault starts fall uniformly within the script's span.

**Actions:** twelve actions starting at 2 000 ms. Each gap is 50…500 (35 %), 500…5 000 (35 %) or 5 000…60 000 ms (30 %). The kinds:

| Kind | Weight | What it does (Lua call in the harness) |
|---|---|---|
| `slider` | 20 % | `k` = 5…40 sets at gaps of 20…250 ms (drawn, printed as sub-steps), each `v` half-steps: `session:set("MV"..text(v), {kind="volume", key="MV", name="Volume"}, "main.volume", v/2)` |
| `main_on` | 8 % | `set("ZMON", {kind="power", key="ZM", name="Main Power"}, "main.power", "on")` |
| `z2_on` | 4 % | `set("Z2ON", {kind="power", key="Z2P", name="Zone 2 Power"}, "zone2.power", "on")` |
| `main_off` | 7 % | `set("ZMOFF", {kind="power", key="ZM", name="Main Power"}, "main.power", "off")` |
| `z2_off` | 3 % | `set("Z2OFF", {kind="power", key="Z2P", name="Zone 2 Power"}, "zone2.power", "off")` |
| `input` | 12 % | `set("SI"..name, {kind="input", key="SI", name="Input"}, "main.input", name)` |
| `surround` | 8 % | `set("MS"..mode, {kind="set", key="MS", name="Surround"}, "main.surround", mode)` |
| `bass` | 5 % | `set("PSBAS "..nn, {kind="set", key="PSBAS", name="Bass"}, "settings.BAS", nn-50)` |
| `mute` | 3 % | `set(m and "MUON" or "MUOFF", {kind="set", key="MU", name="Mute"}, "main.mute", m)` |
| `panel` | 12 % | a change at the receiver: volume, input, mute or surround (25 % each), applied as if received, with the same answer lines, but only if the unit is on and not booting or silent |
| `restart` | 8 % | `driver.lua`'s `start_session()`: `old:stop()`, then a new session with the same options, then `start()` |
| `respace` | 4 % | a new `spacing` (50, 100, 200, 500) then `restart` (what `OnPropertyChanged` does) |
| `idle` | 6 % | nothing |

The harness creates the first session at time 0 (`OnDriverLateInit`).

**Session hooks:** `on_change(path, value)`, `on_connection(label, state)`, `on_refused(name, path)`. Each is logged (§5.3).

## 4. The driver side (engine transcription)

The engine transcribes `dn/session.lua`, `dn/queue.lua` and `dn/link.lua` exactly, with every constant, every timer it creates, in creation order, and every branch the world can reach.

The parser and state are transcribed only as far as the lines of §3 need. Values:
- `main.volume` is the number `MV` value (e.g. 45.5);
- `main.power` / `zone2.power` are `"on"`/`"off"`, and `unit.power` is `"on"`/`"standby"`;
- `main.input` and `main.surround` are text;
- `main.mute` is boolean;
- `settings.BAS` is dB;
- `channels.main.<spk>` is dB.

Paths are the strings `dn.state` returns.

Where the C cannot reasonably transcribe a construct, the engine's comment names the Lua line and how it is matched.

## 5. Formats

### 5.1 Scenario (engine → harness), one line per item, space-separated

```
trial <id> seed <seed> pm_seed <n>
recv unit <standby|on> main <on|off> z2 <on|off> nc <0|1> input <name> vol <half> mute <0|1> ms <idx> bas <n> dyneq <0|1> cv <a> <b> <c> <d> <e> greyed_bas <0|1>
opts spacing <ms> input_pause <ms>
silent <start> <len>          (0..3 lines)
drop <t>                      (0..1)
busy <start> <len>            (0..1)
act <t> <kind> <args...>      (slider: act <t> slider <k> <t1> <v1> <t2> <v2> ...; input: <name>; surround: <mode, spaces as _>; bass: <nn>; mute: <0|1>; panel: <what> <arg>; respace: <ms>)
end <t_end>
```

The harness reads scenarios from stdin, separated by `trial` lines, and writes one output block per scenario.

### 5.2 Counters

| | Name | Rule |
|---|---|---|
| A1 | `spacing` | within one session: two `net.send` calls closer than the session's spacing at the first, or one less than 1 000 ms after a send of `ZMON`/`PWON`/`Z2ON` while the queue is in charge (the heartbeat path counts too) |
| A2 | `slider_lost` | 3 000 ms after the last set of a slider burst, with the unit on and not booting from the burst's start, the link `connected` through the burst, no fault window or drop and no later action in those 3 s: the receiver's `vol` ≠ the last value asked for |
| A3 | `queue_growth` | the queue's size exceeds 64 at any moment (read through `queue:size()`; the engine reads its own) |
| A4 | `silence_missed` / `silence_early` | a silent window longer than 100 000 ms that starts while connected, with no restart inside it: the link has not left `connected` 100 000 ms after its start / the link went `lost` less than 24 000 ms after the last line the receiver sent (60 000 ms before PF2 made the heartbeat 5 s, lost at the 6th unanswered) |
| A5 | `backoff` | two `net.connect` calls closer than 5 000 ms within one session; while the link is `refused`, closer than 60 000 ms |
| A6 | `probe_noise` | an `on_change` while `session:silent()` is true (the hook is not called then; the engine judges its own flag the same way) |
| A7 | `state_stale` | at the trial end, with the link `connected` for the last 30 000 ms, no fault window open and no drop in the last 30 000 ms and the unit on and not booting: any of `main.power`, `main.volume`, `main.mute`, `main.input`, `main.surround`, `settings.BAS` in `dn.state` ≠ the receiver's |
| A8 | `false_refusal` | `on_refused` for a path whose `expected` value the receiver echoed within 5 000 ms of the command's write |
| A9 | `double_connect` | `net.connect` while the receiver still holds a connection (one client only, D2) |

**Recorded for information:** `connects`, `refused_reports`, `lost_reports`, `writes`, `writes_lost` (sent while disconnected), `coalesced` (sets that never reached the wire), and `detect_ms_max` (the longest silence-to-lost delay).

### 5.3 Output (harness and engine `--parity`, identical text)

```
trial <id>
w <t> <line without \r> <0|1 delivered>      every net.send, in order
c <t>                                        every net.connect
x <t>                                        every net.disconnect
s <t> <state>                                every on_connection (the link's state name)
ch <t> <path> <value>                        every on_change (value: %.1f for numbers, text, true/false)
rf <t> <name>                                every on_refused
n <counter> <count>                          every §5.2 counter, in table order, zeros included
end
```

Parity is a byte-for-byte equality of these blocks. `--trace` adds `# ` comment lines (receiver lines, state) that parity ignores.

## 6. What the model leaves out

- Variables, events and Programming above the proxy (stage 3); the tuner and media player proxies (5002-5004).
- TCP chunking: each line is its own chunk. The fake runtime's seeded splitter covers reassembly in busted.
- The tuner, and channel and setting families beyond BAS and DYNEQ (Zone 2, HEOS and Bluetooth came in with §9).
- A wall clock that jumps (#11 item 1): time is one monotonic clock.
- Director's own behaviour on update beyond `stop()` then `new()`.

## 7. Known issues the model should see

From #11: item 2 (a respace's stale OFFLINE reaching the new link) and item 3 (the heartbeat bypassing the queue: A1). Both were reproduced and fixed in #12 (§8).

## 8. Findings

### 2026-12-08, seed 1, 10⁶ trials (#12)

Runtime: 1.07 s on the RTX 4080 (one acquire turn), 1.72 s on 16 CPU threads. Parity: `--parity 20000` identical, `--device-parity 262144` identical. Full tables and traces: `~/projects/gpu-toolkit/results/avrsim.md`.

| Counter | First run | After the model fixes and the driver fixes |
|---|---|---|
| A1 spacing | 167 867 | 0 |
| A2 slider_lost | 233 064 | 1 (by design: a power pause plus a 2 s input pause outlast the 3 s judge) |
| A7 state_stale | 132 160 | 1 483 (open, #14) |
| A9 double_connect | 1 326 432 | 0 |
| A3, A4, A5, A6, A8 | 0 | 0 |

**Real driver bugs found and fixed in #12:**
- `Z2CVEND` ended the connect read early, so later answers were reported as changes.
- The heartbeat bypassed the queue (A1, #11 item 3). It now goes through the queue.
- A restart's stale OFFLINE turned the new link `lost` (#11 item 2). OFFLINE before ONLINE is now ignored, and the connect timeout covers a real failure.
- Control4 commands waited behind the 40 connect-time queries (20 s at 500 ms spacing). Reads are now low priority.
- A standby connect, or a power-on during the read, left input, volume, surround and bass unknown. The driver now re-reads on every power-on, and once after a read that timed out.

**Model errors found and fixed (by parity and tracing):**
- A4 could never fire (windows too short).
- A9 counted every restart.
- A1 compared gaps across sessions.
- A2 counted sliders in standby.
- Replies could overtake each other on one TCP stream (C15).
- A4 did not exclude silences overlapped by drops (C16).
- A2 did not require the unit to stay on (C17).

**Open (#14):** a receiver that hangs while connected, during a connect read, can leave state stale until the next power-on or reconnect. Two mechanisms are involved:
- a CVEND that ends a read whose first answers were lost;
- a timeout re-read that falls into the same silence.

Hardware has not shown that a receiver hangs this way.

### 2026-12-08, seed 1, 10⁶ trials, the proxy layer (#15, §9)

Driver at `80a6950` (`feature/stage2-15`). Runtime: 2.1 s on the RTX 4080 (one acquire turn). Parity: `--parity 20000` identical (4.7 M lines), `--device-parity 262144` identical. Attribution of each class by re-running the real-Lua harness on trials 0…49 999 against scratch copies of the driver with one candidate fix each (nothing under `src/` changed).

| Counter | Trials hit / 10⁶ | Class |
|---|---|---|
| A2 slider_lost | 9 311 | real: R1 75 %, R6 13 %, R7 2 %; about 9 % left, most in #14's silent windows |
| A7 state_stale | 1 012 | open #14 (every hit has a silent window) |
| B3 over_cap | 115 | real: R5 |
| B4 enforce_rate | 7 | by design: the 2 s limit is per session, and a restart (an owner's action) starts a new one |
| B5 proxy_stale | 19 525 | real: R4 (95 %); 5 % #14, seen through Zone 2 |
| B7 late_command | 9 452 | real: R2 (87 %), R3 (13 %) |
| B8 standby_other_on | 7 200 | real: R8 (100 %) |
| B10 standby_after_on | 8 | real: R9 |
| A1, A3-A6, A8, A9, B1, B2, B6, B9, B11, B12, B13 | 0 | |

**Round 5 (2026-12-08): the fixes in the driver.** R1-R5 and R7-R9 are in `dn/avproxy.lua` (and `refresh()` in driver.lua's `OnPropertyChanged`), each with an avproxy spec that fails without it; R3 keeps §4.4 (15 s from the ask), R8 drops "(or nil)" from §4.1. The harness gained C23 (contexts *hold* and *prop*), the engine the same. Parity: `--parity 20000` identical (4.7 M lines), `--device-parity 262144` identical; 10⁶ trials in 1.80 s on the GPU.

| Counter | Round 4, trials / 10⁶ | Round 5, trials / 10⁶ | Round 5 class (attributed on trials 0…49 999) |
|---|---|---|---|
| A2 slider_lost | 9 311 | 2 027 | R6, by design (§4.4 "Max Volume"): 67 %, the level was mapped before MVMAX was read and the room shows what the receiver did; #14 silent windows 29 %; 4 % other, among them a receiver that drops a zone it just turned on (`fail_on`) while a burst's last level is in flight: the D13 retry turns it back on but does not re-send that level (minor, open) |
| A7 state_stale | 1 012 | 1 010 | #14 (every hit has a silent window) |
| B3 over_cap | 115 | 0 | |
| B4 enforce_rate | 7 | 7 | by design |
| B5 proxy_stale | 19 525 | 1 233 | #14 (all sampled hits have a silent window) |
| B7 late_command | 9 452 | 0 | |
| B8 standby_other_on | 7 200 | 11 | #14: a Zone 2 ON the receiver took while its answers were lost leaves the state "off", so R8's check passes on a stale value (every example has a silent window) |
| B10 standby_after_on | 8 | 0 | |
| all others | 0 | 0 | |

R6, as decided: a level set before `MVMAX` is known maps against the property cap. The receiver clamps at its MVMAX, so main never ends above the cap and D14 has nothing to correct; the level it reports is notified after the read (`on_probe_done`) or by the MVMAX row of §4.2 outside it. The first runs in the traces (the sim's MVMAX never changes); the second has its avproxy spec. Holding main levels until MVMAX is known (tested in a scratch copy) would remove those 67 %.

**Real driver bugs of round 4 (fixed in round 5; each first checked against the hits in a scratch copy):**
- **R1, held level overwrites newer ones.** During a connect read the proxy holds a zone's commands until the read reports the zone on. The read reports it silently, so later commands go out directly, but the hold is still released at `on_probe_done` and writes the older level, input or mute over them. Fix: when a handler sends directly, clear the same field of any hold (`holds[z].level/input/mute = nil`).
- **R2, queued commands after room off.** A volume, input or mute entry still in the queue when `DISCONNECT_OUTPUT` of its zone arrives goes out after it (a ramp's last step, a slider's last value). Fix: `DISCONNECT_OUTPUT` drops `SI<z>`, `V<z>` and `M<z>` from the queue, as `CONNECT_OUTPUT` drops `PW`.
- **R3, a hold outlives 15 s.** `CONNECT_OUTPUT` and the D13 retry re-arm the hold timer, so a held command can go out up to about 30 s after it was asked; §4.4 says at most 15 s. Fix: do not re-arm (tested: every R3 hit goes). Decision for the coordinator: keep §4.4's 15 s from the ask, or restate the invariant.
- **R4, Max Volume change not shown.** Changing `Max Volume (dB)` changes every level the proxy reports, but nothing re-sends `VOLUME_LEVEL_CHANGED`, so the room shows the old level until the next volume report. Fix: `OnPropertyChanged` of Max Volume calls a proxy `refresh()` that re-notifies both zones' volumes (tested: 95 % of B5 hits go).
- **R5, a volume written above a lowered cap.** A volume queued just before Max Volume is lowered goes out above the new cap. Fix (not tested) with R4: `refresh()` also re-clamps a queued `V<z>` (or drops it) and, with Enforce on, enforces main once.
- **R6, the receiver's limit unknown during the read.** A level set during the connect read, before `MV?` has returned `MVMAX`, is mapped against the property cap alone; the receiver then clamps it, or it lands off the asked level. Fix: hold main levels until `main.volume_max` is known, releasing them from `on_probe_done` or from the `volume_max` change. A plain hold is not enough: tested, it leaves levels held when the read had no `MVMAX`.
- **R7, a read longer than a hold.** At 500 ms spacing the 40-query connect read lasts about 20 s, longer than `HOLD_MS`, so commands held at its start are dropped before `on_probe_done`. Fix: at the hold deadline, release instead of drop when the state already reports the zone on.
- **R8, standby with the other zone unknown (K17).** `DISCONNECT_OUTPUT` with Standby When All Zones Are Off sends `PWSTANDBY` when the other zone's power is nil. Right after a (re)connect or restart the read has not reported it yet, so a playing Zone 2 is switched off. Fix: send standby only when the other zone is known "off" (all hits go). §4.1's "(or nil)" should change with it.
- **R9, a stale ON report cancels our OFF.** `_power_changed` clears `own_off[z]` on any report, so the answer to an earlier ON makes a following `CONNECT_OUTPUT` return "already on" while `ZMOFF` and `PWSTANDBY` are still queued. Fix: clear `own_off[z]` only when the zone reports "off" (tested: the hits go).

**Model changes (artifacts found by tracing; harness C20-C22, the engine the same):**
- B7 and B13 measure the time when the proxy asks, not when the queue writes (C20). The queue's own 1 s power pause pushed a release just inside 15 s, or a ramp's last step, past the limit.
- A2 waits for the connect read (C21): a burst the proxy holds by design is released only at `on_probe_done`.
- A ramp of the room counts as another action for its whole span, for C11 (C22).

**#18 (2026-12-09): the stock driver's volume scale.** `level_to_half`/`half_to_level` changed in the driver and the engine together (level N is `MV` N, capped; the report is the whole-dB number, 98 as 100). Parity: `--parity 20000` identical, `--device-parity 262144` identical. 10⁶ trials: slider_lost 2 027 → 379 (R6 is gone: a level no longer scales with a cap that is not yet known; the rest sit in #14 silent windows, 5 of 5 sampled), state_stale 998, proxy_stale 1 203, standby_other_on 11 (all #14), enforce_rate 7 (by design). The new scale exposed one over_cap: the echo of a first write cleared the target while an identical repeat still waited, so `refresh()` did not see it. `refresh()` now re-clamps the last volume queued (`asked`, engine and driver alike, avproxy spec "R5 (#18)"); over_cap back to 0.

**Also seen, no counter:** a release from the hold timer (R7) read as a ramp step (context *timer*) by B6 and B13; round 5 gave it the context *hold* (C23).

**Follow-ups (2026-12-14, #61 and the issues FU1-FU12 of `docs/followups-design.md` close).** The parity-fix timing of PR #60 left two judges stale and one driver redundancy: A4's 60 s became 24 s (PF2), and A3 (`queue_growth`, 12 588 / 10⁶) was the after-ON read (PF9) queueing ZM?, SI?, MV?, MU?, Z2? and Z2MU? while the power-on re-read already held them: `_read_after_on` now skips a query whose `probe:` key is queued (`session:queued`). FU5 (the D13 retry re-sends the last level) first raised B7 `late_command` to 539: it now re-sends only a level the user asked for (not a ramp step or an enforced cap, `asked_ramp`), never later than HOLD_MS after that ask, and not when the receiver already reports it, and the retry drops a level still queued for the off zone (review M1); a held level released after the retry keeps the time of the first held ask. The PR #66 review found a re-read loop in standby (a standby receiver never sends CVEND): standby now closes the read and a heartbeat sets `silence_hit` only outside standby; the simulation's output fell from 706 664 to 615 282 lines on 2 000 trials. The harness counts PULSE_VOL_* as the room's volume ask, as SET_VOLUME_LEVEL. Parity `--parity 2000 --seed 7` identical. 10⁶ trials:

| Counter | Trials / 10⁶ | Class |
|---|---|---|
| A2 slider_lost | 1 026 | R6 by design and #14 silent windows (§8 round 5) |
| A3 queue_growth | 0 | |
| A7 state_stale | 141 | #14: silences shorter than 5 s just after connect (FU3 re-reads after one unanswered heartbeat only) |
| B4 enforce_rate | 4 | by design |
| B5 proxy_stale | 111 | #14 |
| B7 late_command | 0 | |
| B8 standby_other_on | 7 | #14 |
| all others | 0 | |

## 9. Stage 2: the proxy layer (#15)

Status: **contract**, 2026-12-08, branch `feature/stage2-15`. It extends §1-§5 to `dn.avproxy` (with `dn.volume` and `dn.inputs`) as [`stage2-design.md`](stage2-design.md) §4 defines it. Where this section and §3-§5 differ, this section wins. §4's rule applies to the new modules too: a PR that changes `dn.avproxy`, `dn.volume` or `dn.inputs` updates the engine, the harness and the fixture.

### 9.1 Wiring (what `driver.lua`'s `start_session` does)

- Each session gets its own proxy: `avproxy.new(deps, session, notify, props)`, created after `session_mod.new` and before `session:start()`.
- The session hooks call the proxy after the harness has logged the hook: `on_connection` → `proxy:on_connection(state)`, `on_change` → `proxy:on_change(path, value)`, `on_probe_done` → `proxy:on_probe_done()`.
- `restart` and `respace` run `stop_session()` as `driver.lua` does: `avproxy:stop()`, then `session:stop()`, then the new pair.
- `notify(binding, command, params)` is `C4:SendToProxy`, logged as a `p` line (§9.5).
- `props()` returns the scenario's current properties (§9.3) in `proxy_props()`'s shape.
- The harness hands the proxy a thin view of the session (`set`, `send`, `drop`, `state`, `link_state`, each forwarding to the real session). The judges of §9.6 watch the proxy's requests through it.

### 9.2 The receiver, changed and added

**Inputs.** `INPUTS` becomes the 13 SI codes of stage2-design §1, in that order: `SAT/CBL, DVD, BD, GAME, MPLAY, AUX1, AUX2, TV, CD, PHONO, TUNER, NET, BT`. The 1-based `INPUT_MODE` is 2, 2, 3, 2, 4, 2, 2, 2, 1, 1, 1, 1, 1.

**New receiver state (scenario `recv` keys):**
- `z2input`: a code;
- `z2vol`: half-steps 0…196;
- `z2mute` 0|1;
- `mvmax`: the receiver's volume limit in half-steps;
- `bt_net` 0|1 (R37: this receiver reports Bluetooth as `NET` in every line);
- `fail_on`: how many zone power-ons fail.

`rep(code)` is `NET` when `code` is `BT` and `bt_net` = 1; otherwise it is the code.

**Rows that change or are new** (unit on unless stated):

| Received | Effect | Answer lines |
|---|---|---|
| `Z2?` | none | standby: `Z2OFF`. On: `Z2ON`/`Z2OFF`, `Z2<rep(z2input)>`, `Z2<vol text of z2vol>` (ASSUMED until hardware check 9) |
| `Z2MU?` | none | `Z2MUON`/`Z2MUOFF` (no longer FIXED) |
| `MV?` | none | `MV<vol text>`, `MVMAX <vol text of mvmax>` |
| `MV<2 or 3 digits>` | `vol` = value, clamped to `mvmax` | `MV<vol text>` |
| `SI<code>` (any of the 13) | as §3.2 | `SI<rep(code)>`, the 5 `CV`, `MS<old>`, `MS<new>` |
| `Z2<2 or 3 digits>` | `z2vol` = value, clamped to 196 | `Z2<vol text>` |
| `Z2MUON`/`Z2MUOFF` | `z2mute` | the same line |
| `Z2<code>` (any of the 13) | `z2input` = code | `Z2<rep(code)>` |
| `PWSTANDBY` | `main` = off, `z2` = off, `unit` = standby | `ZMOFF`, `Z2OFF`, `PWSTANDBY` |

**Failing power-on (D13).** A power-on command (`ZMON` or `PWON` for main, `Z2ON` for Zone 2) that turns its zone from off to on, while `fail_on` > 0, fails:
- `fail_on` is decremented;
- after the command's normal effect and answer draws, the receiver draws `d = 1000 + pm(2001)`;
- at `t_f` = (`boot_end` if this command booted the unit, else now) + `d`, a receiver event runs. If the zone is still on, it goes off, and the unit goes to standby if both zones are off. The answer is `ZMOFF`|`Z2OFF` (plus `PWSTANDBY` if now standby), with its first line at `t_f` (C15 applies).
- The event belongs to the receiver: a silent window, the link or a restart do not stop it. Its lines are delivered under C6 as usual.

### 9.3 The driver's properties

The scenario line `props max_db <n> enforce <0|1> step_main <0.5|1|2> step_z2 <1|2> standby_all_off <0|1>` gives the starting values. A `prop` action changes one of them. `props()` returns:
- `max_db` as a number;
- `enforce_max` and `standby_all_off` as booleans;
- `step_main` and `step_z2` as numbers.

**Draws:**
- `max_db` is 0 (50 %), else uniform −40…18;
- `enforce` is 1 (80 %);
- `step_main` is 1 (60 %), 0.5 (20 %) or 2 (20 %);
- `step_z2` is 1 (70 %) or 2;
- `standby_all_off` is 1 (40 %).

### 9.4 The script (replaces §3.4's actions)

**The receiver at the start (§3.4 plus):**
- `input` and `z2input` are uniform over the 13 codes;
- `mvmax` is 196 (55 %), else 160, 140 or 120 (15 % each);
- `vol` is 0…min(160, mvmax);
- `z2vol` is 0…120;
- `z2mute` 20 %;
- `bt_net` 30 %;
- `fail_on` is 0 (85 %), 1 (10 %) or 2 (5 %).

**Actions.** Sixteen actions with §3.4's gaps. `z` is 0 (main, 70 %) or 1 (Zone 2), and `OUTPUT` is `4000 + z` unless stated. Every room command is `avproxy:command(5001, CMD, params)` on the current proxy.

| Kind | Weight | Printed args | What it does |
|---|---|---|---|
| `slider` | 15 | `z k t1 v1 … tk vk` | `k` 5…40 `SET_VOLUME_LEVEL {LEVEL=v, OUTPUT}` at gaps of 20…250 ms. Levels are 0…100. |
| `connect` | 10 | `z` | `CONNECT_OUTPUT {OUTPUT}` |
| `disconnect` | 7 | `z mode` | Zone 2: `audio`, which is `DISCONNECT_OUTPUT {OUTPUT=4001}`. Main: `both` (50 %, a room off: `{OUTPUT=2000}` then `{OUTPUT=4000}` at the same instant), `audio` (25 %, `{OUTPUT=4000}`) or `video` (25 %, `{OUTPUT=2000}` alone: Watch, then Listen). |
| `input` | 12 | `z id out` | `SET_INPUT {INPUT=id, OUTPUT=out}`. The source is uniform over the 13. For main, a source with video uses its video id and `out` 2000 (50 %); otherwise the audio id and `4000 + z`. |
| `pulse` | 5 | `z dir` | `PULSE_VOL_UP` (dir 1) or `PULSE_VOL_DOWN` (−1) |
| `ramp` | 5 | `z dir stop_t` | `START_VOL_UP`/`_DOWN` at t, then the matching `STOP_VOL_*` at `stop_t` = t + 250…4000. `stop_t` is −1 (no STOP) 15 % of the time. |
| `mute` | 5 | `z on\|off\|toggle` | `MUTE_ON` / `MUTE_OFF` / `MUTE_TOGGLE` |
| `onoff` | 2 | `ON\|OFF` | the plain `ON` / `OFF` with params `{}` |
| `standby` | 2 | | the Receiver Standby action: `session:send("PWSTANDBY", {kind="power", key="PW"})` on the current session |
| `prop` | 5 | `name value` | sets one property (§9.3); the name is drawn uniformly over the five. For `max_db` and `enforce` it then calls `proxy:refresh()` (round 5) |
| `surround` | 4 | as §3.4 | `session:set` as in §3.4 (a stand-in for stage 3) |
| `bass` | 2 | as §3.4 | the same |
| `panel` | 13 | `what args` | at the receiver, as if received, only when the unit is on, not booting and not silent. The kinds:<br>`volume h` (0…mvmax) 20;<br>`input code` 15;<br>`mute 0\|1` 10;<br>`surround mode` 10;<br>`z2volume h` (0…120) 10;<br>`z2input code` 10;<br>`quick code h`: `SI<code>`, then `MV<h>` with h 0…mvmax (a Quick Select or app start), 15;<br>`off z`: `ZMOFF`/`Z2OFF`, 10. |
| `restart` | 6 | | as §3.4 (with the proxy, §9.1) |
| `respace` | 3 | `ms` | as §3.4 |
| `idle` | 4 | | nothing |

**Scheduling (C2):** a ramp schedules its START and, if any, its STOP, in that order in its slot. The trial ends at the last instant (an act, a slider sub-step or a STOP) plus 120 000 ms.

### 9.5 Output additions (§5.3)

```
p <t> <command>[ <K>=<V>]...     every notify(5001, ...): params sorted by name, numbers as integers
```

`--trace` adds `# room <t> <command> <result>` (the string `command` returns).

### 9.6 Counters B1-B13 (after A1-A9; §5.2 table order continues)

**Terms:**
- An **ask** is a call the proxy makes to `session:set` or `session:send` (`session:drop` is not an ask). It is classified by its queue key: `P<z>` (power), `SI<z>`, `V<z>`, `M<z>` or `PW`.
- The **context** of an ask is what was running:
  - *room* `CMD`: `proxy:command`;
  - *change* `path`: `proxy:on_change`;
  - *probe_done*;
  - *hold*: the hold timer releasing a zone's hold (C23: the harness sees a `deps.after` callback during which the zone's hold, present when it started, is gone at the ask; the engine runs `EV_T_HOLD` in this context). For B7 it is a hold released, like *probe_done*;
  - *prop*: `proxy:refresh()` after a `prop` action on `max_db` or `enforce`, as driver.lua's `OnPropertyChanged` calls it (C23). B4 does not judge it;
  - *timer*: any other `deps.after` callback (a ramp tick).
- A **room mark** is a number taken from one counter that increases by one at each room command and each time any session's link leaves `connected`.

| | Name | Rule |
|---|---|---|
| B1 | `unasked_on` | An ON ask for zone z (`ZMON`/`Z2ON`) counts unless one of these holds: its context is *room* `CONNECT_OUTPUT` of z (this sets `conn_t[z]` = now and resets z's retry and reselect counts); or its context is *change* `<zone>.power`, it is the first such retry since `conn_t[z]`, and now − `conn_t[z]` < 15 000. |
| B2 | `reselect` | An input ask in context *change* `<zone>.input` (an I4 reselect) counts unless it is the first since `conn_t[z]` and now − `conn_t[z]` < 15 000. |
| B3 | `over_cap` | A volume write (`MV<d>` or `Z2<d>`) whose half-steps exceed `cap_half(max_db)` with the property's value at the write, `mvmax` ignored |
| B4 | `enforce_rate` | A main volume ask in context *change* `main.volume` (a D14 enforcement) counts if the previous one, in any session, was less than 2 000 ms earlier, or if `enforce` is 0 |
| B5 | `proxy_stale` | At the trial end, under A7's conditions, for each zone, a mismatch counts (once per trial). For each zone: the last `VOLUME_LEVEL_CHANGED` for `OUTPUT 4000+z` ≠ `half_to_level(vol_z, cap_half(max_db, z = 0 and mvmax/2 or nil))`; the last `MUTE_CHANGED` ≠ the receiver's mute; or the last `INPUT_OUTPUT_CHANGED` for `OUTPUT 4000+z` ≠ the audio id of the receiver's source. The input is skipped when `rep` of the source is `NET` (R37: the driver cannot know). |
| B6 | `ramp_tail` | A volume ask in context *timer* for zone z after a STOP of z, a `DISCONNECT_OUTPUT` of z or a link leaving `connected`, any of which came later than z's latest START (by room mark) |
| B7 | `late_command` | Each ask is stored by key with `asked_at`: now, or for an `SI`/`V`/`M` ask in context *change* `<zone>.power`, *probe_done* or *hold* (a hold released), the time of the zone's latest `SET_INPUT` / `SET_VOLUME_LEVEL` / `MUTE_ON`-`MUTE_OFF`. A write with that key from the same session takes the stored ask. It counts if, at the ask, now − `asked_at` > 15 000 (C20: the queue's pacing is not the proxy's), or if a `DISCONNECT_OUTPUT` of its zone came after the ask (by room mark) and the write is not an OFF. |
| B8 | `standby_other_on` | A `PWSTANDBY` write whose stored `PW` ask came from `DISCONNECT_OUTPUT` of z (not the Receiver Standby action), while the receiver's other zone is on |
| B9 | `onoff_sent` | any ask in context *room* `ON` or `OFF` |
| B10 | `standby_after_on` | A `PWSTANDBY` write whose stored `PW` ask came from a `DISCONNECT_OUTPUT`, when a `CONNECT_OUTPUT` of either zone came later (by room mark) |
| B11 | `z2_half_db` | A `Z2<d>` volume write with an odd number of half-steps (Zone 2 takes whole dB) |
| B12 | `video_off` | Any ask in context *room* `DISCONNECT_OUTPUT` whose `OUTPUT` is 2000…2999 (a video-only disconnect never powers anything off) |
| B13 | `ramp_overrun` | A volume write whose stored ask came from a ramp tick (context *timer*) asked more than `RAMP_MAX_MS` + `RAMP_MS` (10 250 ms) after that zone's latest START (C20) |

**Changes to §5.2:**
- **A2** judges `SET_VOLUME_LEVEL` bursts of zone z. It also needs zone z on at the first set and at the judge. A judge that falls during a connect read moves 3 s later until the read is done (C21). A ramp counts as another action from its START to its STOP, or for 10 250 ms without one (C22). The target is `level_to_half(last level, cap_half(max_db, z = 0 and mvmax/2 or nil))`, compared with `vol` or `z2vol`. For Zone 2 it is first rounded to whole dB as the driver writes it: `2 * floor(h/2 + 0.5)`, and if that exceeds the cap, `cap - cap % 2`.
- **A7** compares `main.input` with `rep(input)`.
- **A8** accepts an echo of any value in a table `expected`.

**Recorded for information,** in addition: `notifications`, `holds` (asks released from a hold) and `enforcements`.
