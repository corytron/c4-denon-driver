# Stage 3b review (#24)

One reviewer (Opus), 2026-12-09, diff `main...feature/stage3b-21`. No blockers.

| # | Severity | Finding | Outcome |
|---|---|---|---|
| M1 | major | The gate was open during the first read of each connection: commands, and the power-on sets avproxy held, could reach a replaced receiver before its serial was read. | Fixed. `VIALL2?` is the first query. While a serial is stored, commands are refused from every link change until this connection's serial is read, and a read with no serial opens the gate. Identity runs first in `on_probe_done`. |
| M2 | major | The serial could reach the debug log through the `state … = …` line of `on_change`. | Fixed. Identity lines go to their own `on_identity` hook, never to `on_change`. A spec runs with Debug Mode on and a late reply. |
| m1 | minor | `_enforce` writes the volume cap to a blocked receiver. | Kept and documented: it only lowers the volume (stage3b-design §2). |
| m2 | minor | `state.info` survived a reconnect, so an old serial could pass as "confirmed". | Fixed. `info` is cleared at every connect. |
| m3 | minor | Filtering `RegisterSystemEvent` by our own device id is undocumented. | Fixed. It registers for device 0, the documented "all devices", and retries at most once every 10 s. |

Sim: the engine treats the identity line as having no state path. Parity is 0 mismatches at 20,000 trials, and GPU = CPU at 262,144.
