# Ambient panel review (#26)

One reviewer (Opus), 2026-12-09, diff `main...feature/ambient-panel-25`. No blockers.

| # | Severity | Finding | Outcome |
|---|---|---|---|
| M1 | major | Echo race: a second send before the first echo arrived made the late echo look like a manual change, which paused following until power-on. | Fixed. A report of any value sent in the last 10 s is the module's own echo. A spec covers two sends with an out-of-order echo. |
| m1 | minor | After power-on, the first `DIM` answer of the re-read could pause following when the connect read never got `DIM`. | Fixed. The first value the module sees is no change. It notes the panel's value at each check and at the end of the connect read. |
| m2 | minor | The shared queue key `DIM` could replace a waiting Dimmer Programming command. | Fixed. The key is now `ambient:DIM`. |
| m3 | minor | Nothing checked when the identity gate opened, and a manual change made while the link was down is overwritten at reconnect. | Confirm New Receiver now triggers a check. The reconnect overwrite is documented (contract AL14). |
