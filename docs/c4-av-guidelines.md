# Control4 AV guidelines: the checklist for RealAVR

Status: research, 2026-12-08, input to the v1 contract ([`design.md`](design.md)). Each row is one thing Control4's own AV devices and the `receiver` and `tuner` proxies are expected to do, with the SDK file it comes from and where RealAVR stands. **Status** is `to do` or the decision (D1-D11) that answers it; a row is closed only when the contract names it and a test or a Composer check shows it. Edge cases that explain a row are in [`edge-cases-control4.md`](edge-cases-control4.md) (K ids).

Sources (read-only SDK reference, paraphrased, never copied):

- **PP** `~/c4-tools/reference/docs-driverworks-proxyprotocol/source/includes/<folder>/<file>`; folders used: `19_receiver_capabilities`, `20_receiver_protocol_notifications`, `21_receiver_proxy_commands`, `21.5_receiver_proxy_events`, `25_tuner_capabilities`, `26_tuner_protocol_notifications`, `27_tuner_proxy_commands`, `8_audio_video_switch_proxy_commands`, `116_proxy_and_protocol_best_practices`
- **FUND** `.../docs-driverworks-fundamentals/source/includes/`, **API** `.../docs-driverworks-api/source/includes/`, **XML** `.../docs-driverworks-xml/source/includes/`

Marks: **LIVE** = needs a check on the owner's controller (listed in section 12). Where the SDK pages disagree or are silent, section 11 says so.

## 1. Power and rooms

| Id | Expectation | Source | Status |
|---|---|---|---|
| P1 | A zone is switched on and off by the room: `CONNECT_OUTPUT` and `DISCONNECT_OUTPUT`, with the output binding id. | PP `21/_3-CONNECTOUTPUT`, `_5-DISCONNECTOUTPUT` | D5 (behaviour spec P1), to do in code |
| P2 | Plain `ON`/`OFF` exist to show power in Composer and Navigator's device list only; any behaviour based on them is the driver's. | PP `21/_26-ON`, `_25-OFF` | to do (new decision N8) |
| P3 | Send `ON`/`OFF` notifications from the receiver's own state, never as an echo of a command. | PP `20/_8-ON`, `_7-OFF`; PP `116/_1` | D3 |
| P4 | Director ignores AV notifications it did not ask for and never re-runs pathing; the driver does not select other devices or rooms on its own, and any such feature is dealer-selectable. | PP `116/_1-AVPATHINGUNSOLICITEDNOTIFICATIONSANDCONTROL4UI` | D3, D9 |
| P5 | Commands may arrive together or out of order (a pick sends power and input at once): keep the desired state, apply the latest. | PP `116/_1`; FUND `23/_1` | D5 |
| P6 | A driver detects a lost link itself (heartbeat), handles commands sent meanwhile, and reconnects. | FUND `23_command_handling_and_dropped_connections/_1` | D6 |
| P7 | One zone off must not take the other zone down. | PP `21/_5` (output id) | to do (N6) |
| P8 | No surprise power: settings never wake the receiver; the network-standby choice is a dealer property. | owner rule; PP `116/_1` | D8, D9 |
| P9 | The tuner proxy follows the receiver: off when the main zone is off and the tuner is not in use. | PP `26/_3-OFF` (tuner OFF notification) | D1 (behaviour spec P5) |

## 2. Capabilities (declared, then honoured)

| Id | Expectation | Source | Status |
|---|---|---|---|
| CP1 | Capabilities tell the proxy what the device can do; declare exactly what is implemented: dead Navigator controls come from declaring more. | FUND `12_capabilities/_1`; XML `45_capabilities_xml/_1` | to do |
| CP2 | Discrete volume, up/down volume, discrete and toggle mute, discrete loudness (only if mapped), up/down bass and treble, discrete bass and treble, balance. | PP `19/_13`, `_19`, `_11`, `_15`, `_10`, `_14`, `_17`, `_18`, `_9`, `_12`, `_8`, `_16` | D4, D7; balance: none on this model |
| CP3 | Audio and video consumer and provider counts must equal the connections in the XML. | PP `19/_1-AUDIOCONSUMERCOUNT`, `_2`, `_21`, `_22` | to do (N4) |
| CP4 | Audio and video signal sense and `can_switch_separately` change what Composer shows and what programming can use; declare only with feedback. | PP `19/_7`, `_20`, `_5` | to do |
| CP5 | The slider's rate of volume commands is a capability (750 ms default, nothing below 200 ms advised). | PP `116/_4-OS3NAVIGATORUIANDVOLUMECONTROL` | D5, to do (K19) |
| CP6 | Surround modes are declared as ids and names in the capabilities. | FUND `26.5_jumpstart/_3-Configuration` | D1, to do (N3) |
| CP7 | A change to capabilities needs the owner's controller reboot; they are frozen at 1.0. | FUND `13_.../_2-PROCESSFLOW`; HOUSE | D1, D10 |

## 3. Connections and binding ids

| Id | Expectation | Source | Status |
|---|---|---|---|
| CN1 | Ranges: control 1-999, video in 1000-1099, video out 2000-2999, audio in 3000-3099, audio out 4000-4999, proxy 5000-5999, network 6000-6999, room 7000-7999. | FUND `11_connections/_1`; PP `21/_44-SETINPUT` | to do (N4) |
| CN2 | Receiver audio outputs start at 4000 or proxy events misfire. | PP `21.5/_0-HEADER` | to do |
| CN3 | The room connection (auto-binding) must use id 7000. | PP `116/_2-AUTOBINDINGSANDTVDRIVERS` | to do |
| CN4 | Multi-proxy drivers: one proxy connection per proxy (5001 receiver, 5002 tuner), class `RECEIVER`, `TUNER`. | FUND `11_connections/_5-PROXYBINDINGMULTIPLE` | D1 |
| CN5 | A network connection (TCP port for the receiver) with `auto_connect` and `keep_connection` options. | FUND `11_connections/_1`; XML `50_connections_xml/_95`, `_105` | D2, to do |
| CN6 | Connections may be added in an update, never changed or removed. | FUND `14/_2` | D1 |
| CN7 | Whether the receiver is part of the video path (HDMI out toward a sync box and projector) is decided once and frozen. | FUND `11_connections/_1`; PP `21/_44` | to do (N7) |

## 4. Input

| Id | Expectation | Source | Status |
|---|---|---|---|
| I1 | `SET_INPUT` carries an input binding id, a path list and an optional output; map each binding id to one receiver input, fixed. | PP `21/_44-SETINPUT`, `_45-SETOUTPUTINPUT` | to do |
| I2 | Report `INPUT_OUTPUT_CHANGED` from the receiver's own input events, including changes from its remote. | PP `20/_4-INPUTOUTPUTCHANGED` | D3 (behaviour spec I3) |
| I3 | Prefer discrete input select; `PULSE_INPUT` cycles and lands anywhere. | PP `21/_34-PULSEINPUT` | to do |
| I4 | Name inputs and outputs as on the receiver's back panel, in Composer's connection names. | owner rule; FUND `11_connections/_1` (`connectionname`) | to do |
| I5 | An input the zone cannot play changes nothing and says so in the log. | PP `116/_1` | to do (K15) |
| I6 | `GET_AUDIO_INPUTS` is sent to protocol drivers of AV switches at proxy start; the receiver page does not list it, so log it and ignore. | PP `8/_8-GETAUDIOINPUTS` | to do |

## 5. Volume, mute, loudness, tone

| Id | Expectation | Source | Status |
|---|---|---|---|
| V1 | `SET_VOLUME_LEVEL` (level, output), `PULSE_VOL_UP/DOWN`, `START_VOL_*`/`STOP_VOL_*` all carry the output id. | PP `21/_49`, `_36`, `_37`, `_63`, `_64`, `_77`, `_78` | D4, D5 |
| V2 | Report `VOLUME_LEVEL_CHANGED` (level, output) from the receiver. | PP `20/_10-VOLUMELEVELCHANGED` | D3, D4 |
| V3 | A ramp ends at its `STOP`, at the cap and at a time limit; a lost `STOP` must not leave it running. | PP `21/_77`, `_78` | D4 |
| V4 | The percentage maps onto a documented dB range with a dealer cap; 100 % never means the receiver's top. | owner rule | D4 |
| V5 | `MUTE_ON`, `MUTE_OFF`, `MUTE_TOGGLE` (toggle from known state); report `MUTE_CHANGED`. | PP `21/_12`, `_13`, `_14`; PP `20/_6` | D3, to do |
| V6 | `MUTE_CHANGED` and `LOUDNESS_CHANGED` list no output id, volume does: with two zones the target is unclear. | PP `20/_6`, `_5`, `_10` | to do (LIVE C2) |
| V7 | Loudness: on, off, toggle; report `LOUDNESS_CHANGED`. Declare only if mapped to a real receiver setting. | PP `21/_9`, `_10`, `_11`; PP `20/_5` | to do |
| V8 | Bass and treble: up/down pulses, starts and stops, `SET_BASS_LEVEL`, `SET_TREBLE_LEVEL` (the bass page lists no level parameter), `BASS_LEVEL_CHANGED`, `TREBLE_LEVEL_CHANGED`. | PP `21/_43`, `_47`, `_32`-`_33`; PP `20/_3`, `_9` | D7, to do |
| V9 | Balance commands exist in the proxy; none on this model: declare no balance and ignore them. | PP `21/_42-SETBALANCE`; PP `19/_8`, `_16` | D1 (behaviour spec V7) |
| V10 | Navigator's EQ panel exists for the Amplifier and AV Switch proxies only; the receiver proxy gets no EQ screen. | FUND `27_proxy_specific_info/_10-AMPLIFIERNAVEQ` | to do (K41) |

## 6. Surround

| Id | Expectation | Source | Status |
|---|---|---|---|
| S1 | `SET_SURROUND_MODE` (mode id, output) selects; `SURROUND_MODE_CHANGED` (output, mode id) comes from the receiver's own report, never from the command. | PP `21/_46`; PP `20/_11` | D3, to do |
| S2 | `PULSE_SUR_UP` cycles presets; accept it, advance from the receiver's reported mode. | PP `21/_35-PULSESURUP` | to do |
| S3 | The surround id list is permanent: ship the superset this model can report. | FUND `26.5_jumpstart/_3-Configuration` | to do (N3) |
| S4 | Quick Select and tone entries are not surround modes. | behaviour spec B5 | D7 |

## 7. Tuner

| Id | Expectation | Source | Status |
|---|---|---|---|
| T1 | Declare channel, preset and tune capabilities and `has_feedback`; `preset_count` is a capability. | PP `25_tuner_capabilities/*` (`has_discrete_channel_select`, `has_discrete_preset`, `has_preset_up_down`, `has_tune_up_down`, `has_feedback`, `preset_count`) | D1, to do |
| T2 | After `INPUT_CHANGED` (band `AMBand`/`FMBand`, min, max, spacing) send `CHANNEL_CHANGED` at once or Navigator does not update. | PP `26/_1-CHANNELCHANGED`, `_2-INPUTCHANGED_` | to do |
| T3 | Commands: `SET_CHANNEL` (channel string, band), `SET_PRESET`, `PRESET_UP/DOWN`, `TUNE_UP/DOWN`, `SET_INPUT`. | PP `27/_27.5`, `_28`, `_21`, `_22`, `_42`, `_43` | D1 |
| T4 | Tuner antenna ids 3000/3001 mean AM and 3002/3003 FM in Navigator; the `SET_CHANNEL` example shows other ids: pin the map by a check. | PP `26/_2-INPUTCHANGED_` vs `27/_27.5` | to do (LIVE C9) |
| T5 | Radio text and station name (RDS) are optional; the receiver sends them on regional models only. | PP `26/_5-RADIOTEXTCHANGED`, `_6-PSNCHANGED` | to do (behaviour spec T2) |

## 8. Feedback and truth

| Id | Expectation | Source | Status |
|---|---|---|---|
| F1 | For each proxy command send the documented notification for what happened, from the device's answer. | PP `116/_1` | D3 |
| F2 | Notifications use `C4:SendToProxy` on the proxy binding with the documented parameter names. | API `25_proxy/_6-SendToProxy` | to do |
| F3 | A command for something the device cannot do is accepted, changes nothing, and leaves a log line; unknown command names are accepted too (menu keys, numbers, `INFO`, `RECALL`, pages). | PP `21/_8-INFO`, `_15`-`_24` (numbers), `_40-RECALL`, `_27`/`_28` | to do |
| F4 | State the receiver cannot report is "last commanded" and named so (D3's exceptions). | owner rule | D3 |

## 9. Composer surface

| Id | Expectation | Source | Status |
|---|---|---|---|
| U1 | Commands: names by function; parameters typed (`LIST`, `DYNAMIC_LIST`, ranged, string); `sort_order` groups them. | FUND `9_commands/_1-COMMANDS`; XML `35_commands_xml/_40-type` | D7 |
| U2 | `DYNAMIC_LIST` parameters need `GetCommandParamList` (OS 3.3.0); never build them from receiver state. | FUND `9_commands/_1-COMMANDS` | D10, to do (N9) |
| U3 | Variables are added in `OnDriverInit`; ids and types are frozen. | API `36_variable/_1-AddVariable`; FUND `14/_2` | D7, to do |
| U4 | Events and conditionals are static XML for the frozen set; dynamic conditionals only for dealer-dependent ones. | FUND `10_conditionals/_10`; XML `40_events_xml/*`, `25_conditionals_xml/*` | D7 |
| U5 | Properties: dealer settings, tooltips, read-only status rows, ranges; a dynamic list property is rebuilt at init and not persisted. | XML `20_properties/*`; FUND `15_composerpro_interface_into_the_sdk/_2-DYNAMICLISTPROPERTIES` | D4, D5, D9 |
| U6 | Actions are for set-up and tests (`Reconnect Now`, `Report Bindings`), not for state a property should hold. | FUND `15_composerpro_interface_into_the_sdk/_6-ACTIONS` | to do |
| U7 | Debug is Off by default and turns itself off. | behaviour spec C7 | D7 (to do) |
| U8 | Discovery: SDDP supplies the address with a manual override; `C4:GetDiscoveryInfo` is not available at `OnDriverLateInit`. | API `32_serial_network_device/_8-GetDiscoveryInfo` | D2, to do |
| U9 | Persist identity and dealer choices only (`PersistSetValue`); runtime state is Unknown at load. | FUND `24_persisting_driver_data/_1`; API `26.5_persistence/_4` | to do (K34) |

## 10. Documentation and the dealer

| Id | Expectation | Source | Status |
|---|---|---|---|
| X1 | A Documentation tab in the driver file (Markdown or RTF) that explains set-up, the volume scale, standby and the migration steps. | XML `15_common_xml/_70-documentation`; FUND `26_markdown_driver_documentation` | to do |
| X2 | A changelog in the documentation; bump `<version>` and the modified date each build. | FUND `14/_2` | to do |
| X3 | Updates are in place through Composer; no `<replaces>`, no `auto_update`, no new proxy. | FUND `14/_1`, `_2`; XML `15_common_xml/_33.5-replaces` | D11, to do |
| X4 | A dealer expects: room power from the room, volume that is not louder than the room can take, input names that match the receiver, a status row that says why it does not work, and nothing that changes the receiver by itself. | owner rule; PP `116/_1` | D4, D6, D8, D9 |
| X5 | Minimum OS declared and justified; runs on OS 3.x and 4.x. | FUND `9_commands/_1` (3.3.0); API `3_whats_new/_7` | D10 |
| X6 | Control4's own certification program (Connects with Control4 Certified) is not read here: no local copy; treat as out of scope unless the owner asks. | not in the local SDK reference | out of scope |

## 11. Where the SDK is silent or inconsistent

- `SET_BASS_LEVEL` lists only an output parameter; `SET_TREBLE_LEVEL` lists level and output (PP `21/_43`, `_47`).
- `SET_VOL_UP` carries the heading of `STOP_VOL_DOWN`; `START_VOL_UP` lists a "volume level" parameter that `START_VOL_DOWN` lacks (PP `21/_48`, `_64`, `_63`).
- `CONNECT_OUTPUT`'s usage note speaks of a tuner capability, copied from another page (PP `21/_3`).
- `MUTE_CHANGED` and `LOUDNESS_CHANGED` have no output parameter (PP `20/_6`, `_5`).
- The tuner id rule (3000-3003) and the `SET_CHANNEL` example (3027, 3028) disagree (PP `26/_2`, `27/_27.5`).
- Whether Director honours unsolicited volume, mute or input notifications for Navigator is not stated; only pathing is (PP `116/_1`).
- What a command's list value saves (text or index) is not stated (FUND `9_commands/_1`).

## 12. Checks that remain (LIVE, on the owner's controller)

C1 capabilities change needs a reboot; C2 `MUTE_CHANGED` target with two outputs; C3 second telnet client behaviour; C4 room default volume applied on room-on; C5 linked-room off count; C6 list value saved as text or index; C7 room selections after a Director restart; C8 date-versioned Composer rendering; C9 tuner antenna ids as Navigator reads them. All nine are described in [`edge-cases-control4.md`](edge-cases-control4.md) section 9 with the same numbers.

## 13. Totals

67 rows: 9 power (P), 7 capabilities (CP), 7 connections (CN), 6 input (I), 10 volume (V), 4 surround (S), 5 tuner (T), 4 feedback (F), 9 Composer (U), 6 dealer (X). Every `to do` is a row for the contract or a test; none is closed yet.
