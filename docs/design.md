# v1 contract (draft)

Status: **draft**, 2026-12-08, issue #2. Owner-accepted direction (2026-12-08): a clean-room replacement for Denon's Control4 driver, branded "RealAVR for Denon AVR-X2600H". Sources: [`research/behaviour-spec.md`](research/behaviour-spec.md) (B/C/P/I/V/S/T/X rows), [`research/differential.md`](research/differential.md) (G and D rows), [`research/denon-protocol-inventory.md`](research/denon-protocol-inventory.md). Edge cases follow in `edge-cases-*.md` before any code past the session layer.

## Decision index

| # | Decision | Status |
|---|---|---|
| D1 | **Proxies**: `receiver` (bindings: main zone output and Zone 2 output, as Denon's driver has them) and `tuner` (AM/FM). No Bluetooth `media_player` in v1: Bluetooth stays an input, and transport keys come back only with real feedback. A released driver can never change its proxies, so this is final at 1.0. | proposed |
| D2 | **Transport**: the sole telnet client on TCP 23 (one connection at a time). The address comes from SDDP with a manual override property. HTTP on the receiver's web port is used only for reads that telnet lacks (audio signal format, max volume limit), after the probe of #3 confirms the port. | proposed |
| D3 | **State only from the receiver** (CLAUDE.md). Optimistic state is allowed only for settings the receiver cannot report, and each such setting is named here. | proposed |
| D4 | **Volume mapping**: proxy 0-100 maps linearly onto the receiver's dB range from its minimum up to a dealer property "Max Volume (dB)". The default is 0 dB, so 100 % never means +18 dB. Half-dB resolution, round-trip exact. Ramps step 0.5/1/2 dB (property), no acceleration, and stop at the cap. | proposed |
| D5 | **Queue**: one command queue, ≥ 50 ms between commands (property, default 100 ms), 1 s after `PWON`/`ZMON`, and a dealer property for the pause after an input change (default 1000 ms). Repeated volume steps coalesce. | proposed |
| D6 | **Liveness**: the receiver pushes changes, so the heartbeat (`PW?`) runs only after 30 s of silence. The link is declared lost after 2 unanswered heartbeats. Reconnect with backoff 5 s → 60 s. | proposed |
| D7 | **Programming surface** (all discrete, with parameters): sleep timer, auto standby, ECO, dimmer, Quick Select recall/store (main, Zone 2), full surround list, tone on/off and bass/treble set, channel levels, subwoofer level, dialogue level, LFE, MultEQ, Dynamic EQ, Ref level offset, Dynamic Volume, loudness management, Cinema EQ, DRC, Neural:X, restorer, graphic/headphone EQ, lip-sync delay, speaker preset, front A/B, Bluetooth transmitter, HDMI out, HDMI audio out, video processing mode, picture mode, video select, audio input mode, all-zone stereo, panel/remote lock, Zone 2 extras, tuner preset store. Each has a variable and a "changes" event where the receiver reports it, and a conditional for list values. | proposed, trimmed by the edge-case pass |
| D8 | **Never**: `SYRST`, IR (`RC…`) codes where a discrete command exists, firmware update, account credentials, undocumented marker commands. | proposed |
| D9 | **Network control in standby**: a property the dealer sets, read back from the receiver, never changed silently. Its help text says Off means Control4 cannot wake the receiver. | proposed |
| D10 | **Minimum OS**: 3.3.0 stand-in, justified once the API list is fixed. Must run on OS 3.x and 4.x. | open |
| D11 | **Migration**: Composer cannot update Denon's driver in place to this one. The cut-over (new device, connections, room endpoints, programming re-pointed) is one planned Windows-session round, with Denon's driver disconnected first and kept until RealAVR passes. | proposed |

## Control4 guidelines

To be filled from the AV guidelines checklist when the contract leaves draft: room on/off follows CONNECT/DISCONNECT_OUTPUT (behaviour spec P1), volume and mute feedback from the device, inputs and outputs named as on the receiver's back panel, no surprise power changes.

## Open questions for the owner (issue labelled `question`)

1. D4: what should 100 % volume be in your room (default 0 dB)?
2. D1: is the Bluetooth transport tile used today? (It has no feedback; dropping it is proposed.)
