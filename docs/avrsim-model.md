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
| A4 | `silence_missed` / `silence_early` | a silent window longer than 100 000 ms that starts while connected, with no restart inside it: the link has not left `connected` 100 000 ms after its start / the link went `lost` less than 60 000 ms after the last line the receiver sent |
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

- Proxies, variables and events above the session (stage 2; the model grows with them).
- TCP chunking: each line is its own chunk. The fake runtime's seeded splitter covers reassembly in busted.
- Zone 2 volume, the tuner, channel and setting families beyond BAS and DYNEQ, and HEOS and Bluetooth.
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
