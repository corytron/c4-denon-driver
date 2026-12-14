# Stock-parity fixes: the contract (#49-#56)

The source is [research/stock-parity-audit.md](research/stock-parity-audit.md),
its class (a) rows, and the issues it filed. Denon's driver is the highest
source of truth (owner, 2026-12-13): where it and any other source disagree,
RealAVR matches Denon's driver. The two exceptions are hardware evidence and
an owner rule written below.

Every value here is a behaviour fact from the audit, in our own words. The
issue bodies (`gh issue view N -R corytron/c4-denon-driver`) give the detail.

## Decisions

| # | Issue | Decision |
|---|---|---|
| PF1 | #50 | Command Spacing default **250 ms**, range **50-2500**. The first command after idle also waits the spacing. The connect read takes about 15 s at 250 ms; accepted (it is background priority). |
| PF2 | #50 | Changing Command Spacing, Input Change Pause or Power On Pause applies **live**: the queue takes the new value, with no reconnect and no re-read. |
| PF3 | #39 (audit T3) | An input command that repeats the input already current (or already pending) for that zone is sent **without** the input pause. This also removes the doubled pause when Director sends SET_INPUT for both the video and the audio output. |
| PF4 | #56 | Dead link like Denon's driver: `PW?` after **5 s** of silence; the link is lost on the **6th** unanswered poll (about 30-35 s). Reconnect every **5 s** while down, refused or not; the SDDP event still retries at once. Denon's driver outranks the minimize-polling preference here; this is one tiny query per 5 s idle. Fix `docs/design.md` D6 to say so. |
| PF5 | #51 | After a band select, the queue pauses **2000 ms (FM)** or **1250 ms (AM)** before the next command (`queue:pause`, or a meta kind). |
| PF6 | #51 | The Tuner proxy (5002) gets **ON** when the main zone's input becomes the tuner while the zone is on, and **OFF** when the input leaves the tuner or the main zone goes off. |
| PF7 | #51 | Tuner keys: START_CH_UP/DOWN → preset up/down (`TPANUP`/`TPANDOWN`); SKIP_FWD/SKIP_REV → tune up/down (`TFANUP`/`TFANDOWN`); INPUT_TOGGLE flips AM/FM; REQUEST_CURRENT_MEDIA_INFO reads `TMAN?` and `TFAN?`. SCAN_* stay out (no discrete command, D8). AM minimum reported as **520 kHz**. Fix `docs/stage3-design.md` §7's sentence about SET_CHANNEL. |
| PF8 | #52 | Volume Step Main default **0.5 dB** (list 0.5/1/2 kept). Ramp acceleration at low volume, as Denon's driver: up to MV 40, ×4 for a 0.5 step and ×3 for 1 or 2; up to MV 70, ×2; above 70, the plain step. New property **Volume Ramp Rate (ms)**, 50-500, default 250 (replaces the constant). The 10 s ramp guard stays, as a written departure: a lost STOP must not run to the cap. Make it **30 s** to cover a long hold. An MV 99 report is read as level 0. |
| PF9 | #53 | After a zone's ON is echoed, queue background reads: main `ZM?`, `SI?`, `MV?`, `MU?`; Zone 2 `Z2?`, `Z2MU?`. Low priority, one key per zone. The receiver proxy also gets ON/OFF from the whole unit's `PW` (standby → OFF, on → ON), keeping the main zone's feedback. |
| PF10 | #55 | On 5001, for the main zone: MENU → `MNMEN ON`, RECALL and CANCEL → `MNRTN`, GUIDE → `MNOPT`, INFO → `MNINF`, ENTER → `MNENT`, UP/DOWN/LEFT/RIGHT → `MNCUP`/`MNCDN`/`MNCLT`/`MNCRT`. Sent without an echo wait. Digits, STAR and POUND have no discrete command, so they stay out (the no-IR rule); D8 lists them. |
| PF11 | #54 | On 5003 (HEOS Music) and 5004 (Bluetooth): PLAY `NS9A`, PAUSE `NS9B`, STOP `NS9C`, SKIP_FWD `NS9D`, SKIP_REV `NS9E`. Each is sent only while that source is the main zone's input; otherwise logged and dropped. If hardware shows the receiver ignores them on Bluetooth, that becomes a written departure. |
| PF12 | #49 | driver.xml, per the audit's facts: the power-management `<config>` elements with the stock values (always-on method, power delay 7, power command delay 0, power command needed); the FM and AM RF sections; STEREO added to 4000's classes. This changes capabilities, so a controller reboot is needed. |
| PF13 | #45 | Debug Mode turns itself Off after **90 minutes**, as Denon's driver. Fix design.md, which says 2 h. |

## Ownership (one writer per file)

| Owner | Decisions | Files |
|---|---|---|
| A, session | PF1-PF4 | `dn/queue.lua`, `dn/session.lua`, `dn/link.lua`, their specs; the avrsim engine constants in `~/projects/gpu-toolkit/gpu_toolkit/avrsim_engine.c` and `avrsim.py` if needed; `tests/fixtures/avrsim_cases.lua` (`tools/avrsim.sh --write-fixture`, then `--parity 200` with 0 mismatches) |
| B, tuner | PF5-PF7 | `dn/tuner.lua`, `tests/spec/tuner_spec.lua`, `docs/stage3-design.md` §7 |
| C, receiver proxy | PF8-PF11 | `dn/avproxy.lua`, `dn/volume.lua`, `tests/spec/avproxy_spec.lua`, `tests/spec/volume_spec.lua` |
| Coordinator | PF12, PF13; integration | `driver.xml`, `driver.lua`, `docs/design.md`, the manual, `CHANGELOG.md`, frozen surface |

Agents do not edit `driver.xml` or `driver.lua`. One that needs a new
property, a new option passed in, or a routing change in `driver.lua` says
exactly what in its report, and the coordinator integrates it.

- **PF2's live apply:** agent A gives the queue and session a setter, for
  example `session:set_timing{spacing_ms=…}`; the coordinator calls it from
  OnPropertyChanged.
- **PF11:** agent C owns the 5003/5004 handling, because it lives in
  avproxy's binding routing today.

## Rules for agents

- **Clean room:** never open `local/` or `docs/research/behaviour-spec.md`.
  The audit doc and the issues are the source; describe behaviour in our
  words.
- **Code:** Lua 5.1, tabs, `.luacheckrc`, lines under 120, busted with the
  fake runtime (`tests/helpers/fake_c4.lua`, `fake_receiver.lua`).
- **Tests:** every decision gets a spec that fails without the change.
- **Done:** `busted tests` passes for your specs, and `luacheck src tests`
  is clean. The coordinator runs `tools/check.sh`.
- **No git.** Report in ≤1.5k characters: what you changed, what the
  coordinator must integrate (property names, defaults, options), and
  anything uncertain.

## Compared with the stock Denon driver

This contract exists to remove differences. The departures that remain:
- **the 30 s ramp guard** (PF8): Denon's driver ramps until STOP;
- **no remote-key codes** for digits and Zone 2 menu keys (PF10);
- **SCAN_* left out** (PF7).
The reason for each is written beside it above.

## Control4 guidelines

- **Feedback from the receiver** (repo rule): PF6 and PF9 are driven by the
  receiver's reports, never by what was sent.
- **One reboot:** PF12's `<capabilities>` and connection changes ship in the
  same build as everything else, so the house needs one controller reboot.
