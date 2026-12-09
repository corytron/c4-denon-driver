# avrsim: the model of the receiver session (D12, #9)

Status: **contract**, 2026-12-08. Nothing is built yet. This page says what the GPU Monte Carlo of the session layer holds, where each rule comes from, what it leaves out and how the invariants are judged. Findings are added below as a dated record once it runs.

GPU first ([`design.md`](design.md) D12, owner 2026-12-08): the model is built as a GPU engine from the start, not ported later. It is VM-side only and never a driver dependency. It runs through `gpu_toolkit.gpu.acquire(need_mb)` (≤12 GiB, ≤~2 min a turn) on the shared RTX 4080.

## 1. The three pieces

| Piece | File | What it does |
|---|---|---|
| The model | `~/projects/gpu-toolkit/gpu_toolkit/avrsim.py` | It holds the receiver, the link and the queue twice. `Sim` is a torch version (each trial one element of every state tensor, branches as masks), the readable reference that writes traces and cases. The engine is the same rules as scalar C, one trial per CUDA thread (an OpenMP loop on CPU), and it does the runs. Its tests require both to give the same verdict on every trial. |
| The replay | `tests/helpers/avrsim_replay.lua` | It runs one timeline against the **real** modules: `dn.parser`, `dn.state`, `dn.queue`, `dn.link` and `dn.session` under `tests/helpers/fake_c4.lua`, with `tests/helpers/fake_receiver.lua` as the receiver, using the same invariant checks. |
| The fixture and spec | `tests/fixtures/avrsim_cases.lua`, `tests/spec/avrsim_replay_spec.lua` | These are the timelines CI replays on the CPU: hand-written ones, passing trials that cover each invariant, and counterexamples (pending, with their issue, until fixed). |

`tools/avrsim.sh` does three things:
- it runs the model (default 10⁶ timelines) and replays what it kept;
- with `--write-fixture`, it writes the fixture;
- it exits 1 when the model and the Lua disagree, and when a real bug is not yet in the fixture.

The discipline: a counterexample the real Lua also breaks is a real bug. One the real Lua passes means the model is wrong, and the model is fixed.

**The model follows the driver** (owner rule from the Hue project). Every PR that changes `dn.queue`, `dn.link`, `dn.session` or the fake receiver updates the model and the fixture in the same PR.

## 2. The timelines

Each trial draws everything from a hash of (seed, trial id, call site), so a trial replays on its own. Each trial draws:

- **The receiver at the start:**
  - standby (40 %) or on;
  - Network Control In Standby on (85 %) or off;
  - Zone 2 on (20 %);
  - its input, volume (0-98, half steps), mute and surround.
- **The receiver's timings, with jitter:**
  - echo 10-80 ms after a command;
  - boot after `PWON` 800-2 000 ms (silent meanwhile);
  - the input-change burst (`SI`, 5-11 `CV` lines, double `MS`) spread over 50-400 ms.
- **Faults:**
  - in 15 % of trials, up to three windows of 200 ms to 90 s in which the receiver is silent but connected (R-ids of the silent/half-open cases);
  - in 10 %, a drop (OFFLINE) at a random moment;
  - in 8 %, another client holding the port, so connects are refused for 5-120 s;
  - in 5 %, a greyed setting that ignores sets.
- **Twelve actions, with gaps** of 50-500 ms (35 %, to reach slider and button bursts), 0.5-5 s (35 %) or 5-60 s:
  - volume slider bursts (5-40 sets at 20-250 ms) (20 %);
  - a power on of main or Zone 2 (12 %);
  - an input change (12 %);
  - a surround change (8 %);
  - a power off (10 %);
  - a setting set (8 %);
  - a front-panel or remote change at the receiver (12 %);
  - a driver update (in place, state kept: 6 %);
  - a Director start (6 %);
  - a property change of Command Spacing (4 %), within 50-500 ms;
  - nothing (3 %).
- Then 90 s to settle.

These scripts are far denser than an evening in a house, to reach the races.

## 3. The rules modelled

Every rule cites the contract row it comes from (`session-design.md` §5, `design.md` D5/D6/D16/D17). Line references to the Lua are added when the modules land, and kept current by the follow rule.

- **Queue (§5.1):**
  - spacing;
  - 1 000 ms after a power command ending in ON;
  - the input pause;
  - coalescing by key (in place);
  - no sending while the link is not connected;
  - cleared on loss.
- **Link (§5.2):**
  - heartbeat `PW?` after 30 s of silence;
  - lost after two unanswered heartbeats;
  - a 10 s connect timeout;
  - refused after two quick ONLINE→OFFLINE;
  - backoff 5/10/20/40/60 s, reset after 60 s connected;
  - `on_connected` on the first line or after 1 s.
- **Session (§7):**
  - the D16 read sequence in silent mode until `CVEND` plus the last answer, or 5 s;
  - D17 echo tracking with a 5 s deadline into Last Refused.
- **State (§4):**
  - equal values are not changes;
  - the double `MS` reports one change.

## 4. What the model leaves out

- Proxies, variables and events above the session (they arrive in stage 2; the model grows with them).
- The tuner, HEOS and Bluetooth sources, the parser's text families (the parser's own specs and a fuzz cover them).
- TCP chunking (the fake runtime's seeded chunk splitter covers it in busted).
- Events at the same millisecond are taken in a fixed order: timers first, then the receiver, then the script, as the replay serves them.

## 5. Invariants (as both halves judge them)

| | Rule | Judged |
|---|---|---|
| A1 | never two commands closer than the spacing | any two writes less than `spacing_ms` apart; any write less than 1 000 ms after a power-on command |
| A2 | a slider burst ends on its last value | 2 s after the last set of a burst on a connected, answering receiver: the receiver's volume equals the last value asked for (coalescing never loses the final one) |
| A3 | the queue never grows without bound | queue size never exceeds the number of distinct coalescing keys + 32 |
| A4 | a silent receiver is noticed | from the start of a silence while connected, the link leaves `connected` within 30 + 30 + 30 s + spacing; never earlier than 60 s of silence |
| A5 | reconnects back off | two connect attempts are never closer than the current backoff step; while refused, never closer than 60 s |
| A6 | the connect probe is silent | no change is reported upward between `on_connected` and the end of the D16 read |
| A7 | state matches the receiver after settling | at the end, on a connected receiver with no fault window open for 15 s: every state path the receiver reports equals the model receiver's value |
| A8 | a refused set is reported once, and only when refused | Last Refused is set only for a set whose value the receiver never echoed within 5 s, and never for one it did echo |
| A9 | at most one TCP connection at a time | never a `connect` while the previous one has not been closed or reported OFFLINE (D2: the receiver accepts one client) |

Recorded for information:
- the time from a silence to detection;
- reconnects per trial;
- commands sent per action, and how many coalescing removed;
- every count shown for all trials and for those with no fault.

## 6. Findings

None yet. This section becomes the dated record of every run.
