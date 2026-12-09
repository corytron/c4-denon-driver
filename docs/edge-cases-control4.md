# Control4-side edge cases: RealAVR for Denon AVR-X2600H

Status: research, 2026-12-08, input to the v1 contract ([`design.md`](design.md), D1-D11). Companion: [`c4-av-guidelines.md`](c4-av-guidelines.md).

## 0. How to read this

Sources (paraphrased, never quoted):

- **PP** `~/c4-tools/reference/docs-driverworks-proxyprotocol/source/includes/<folder>/<file>`
- **FUND** `.../docs-driverworks-fundamentals/source/includes/`, **API** `.../docs-driverworks-api/source/includes/`, **XML** `.../docs-driverworks-xml/source/includes/`
- **HOUSE**: the owner's Hue project on the same controller (OS 3.x); used once (K8), repeat check C1.

Unmarked claims are cited; **ASSUMED** is our reading; **UNKNOWN** is settled by a check in section 9.

Each case: situation, what the proxy or Director does, risk, handling, decision touched. Marks (the heading's mark is the main one): **A** automatic; **O** offered (a visible Composer action or property, one click); **F** forbidden without a click.

Placeholders: driver **9040**, receiver proxy **9041**, tuner **9042**, "Room A" **9100**, "Room B" **9101**. Proxy bindings 5001 (receiver) and 5002 (tuner) follow the SDK's multi-proxy example [FUND 11_connections/_5-PROXYBINDINGMULTIPLE].

## 1. Install and migration

**K1 First add.** Mark **A**. D2, D3, D9.
Situation: the dealer adds `realavr_x2600h.c4z`; Director builds the receiver (9041) and tuner (9042) proxies. Director: creates proxies and internal bindings once, at add [FUND 14/_2]. Handling: **A** SDDP discovery fills the address (`C4:GetDiscoveryInfo` is not available in `OnDriverLateInit`, so wait for the discovery event) [API 32_serial_network_device/_8-GetDiscoveryInfo]; connect, read everything, change nothing. **F** any setting write (network standby, dimmer, ECO) until a dealer action.

**K2 Added beside Denon's driver: two drivers, one telnet socket.** Mark **A**. D2, D6, D11.
Situation: both drivers point at the same receiver during testing. Director: nothing arbitrates; each opens its own TCP connection. Risk: the receiver takes one telnet client (D2); the loser is refused or dropped, and two drivers retrying knock each other off in turn (ASSUMED, check C3). Handling: **A** detect "connection accepted then closed or refused N times", move to backoff 5 s to 60 s (D6) and show "Receiver is held by another controller" in a read-only property; never alternate. **F** reconnect storms; any "take over" by force. **O** `Reconnect Now`.

**K3 The cut-over.** Mark **O**. D11.
Situation: new RealAVR device added, then room endpoints, connections and programming moved from Denon's device. Director: bindings are made in Composer and programming holds device ids, so nothing follows to a new device by itself (ASSUMED) [FUND 11_connections/_1-OVERVIEW]. Risk: a half-moved project (Room A on RealAVR, Room B on Denon, both sending power). Handling: **O** the Documentation tab carries an ordered dealer checklist (disconnect Denon's network binding, bind RealAVR's, re-point each room endpoint and script); **O** a read-only `Report Bindings` action listing what RealAVR sees on each connection (`C4:GetBoundConsumerDevices`, `GetBoundProviderDevice`) [API 32_serial_network_device/_3, _4]. **F** copying Denon's properties or programming, or pushing `UPDATE_PROPERTY` to Denon's driver [PP 116/_3-USINGTHEUPDATEPROPERTYCOMMAND].

**K4 Denon's driver removed later.** Mark **A**. D6, D11.
Situation: Denon's device is deleted after RealAVR passes, freeing the socket. Risk: RealAVR sits in backoff, or gave up. Handling: **A** the backoff never gives up (cap 60 s), so RealAVR connects within a minute; **O** `Reconnect Now`.

**K5 `<replaces>` and file-name reuse.** Mark **F**. D11.
Situation: the shortcut of declaring Denon's file in `<replaces>`. Director: removes the named driver from the project when ours loads, without warning, and marks the file obsolete in Composer's driver store [XML 15_common_xml/_33.5-replaces]. Risk: deletes Denon's device before the cut-over is verified, against D11. Handling: **F** never declare `<replaces>`; **F** never reuse Denon's file or driver name (D1, final at 1.0).

**K6 Two RealAVR instances.** Mark **A**. D2.
Situation: a second receiver in the house, or the same driver added twice by mistake. Director: `SINGLETON_ID` would block a second instance of the driver in the project [XML 15_common_xml/_72-singletonid]. Risk: a singleton would forbid a legitimate second receiver; no singleton lets two instances fight for one receiver. Handling: **F** `SINGLETON_ID`. **A** each instance claims its receiver by serial or MAC read from the receiver (behaviour spec C5); an instance that finds its receiver already served by a sibling (found with `C4:GetDevicesByC4iName`, a property comparison) reports "duplicate of device N" and stays disconnected [API 25_proxy/_4-GetDevicesByC4iName]. New decision N1.

## 2. Updates of a released driver

**K7 What can never change after 1.0.** Mark **F**. D1, D7, new decision N2.
Situation: every later release is an in-place update, and the project keeps its programming only if the driver's surface keeps its meaning [FUND 14/_2]. Director: keeps properties, persisted data and bindings across the update. Risk: any rename, removal or retype silently breaks saved programming. Handling: **F** changing, per section 8: file name, proxies, binding and connection ids and types, capability counts, surround ids, command and parameter names, list values, variable ids, names and types, event ids and names, conditional ids and names, property names and types. **A** a CI check compares the built XML against a frozen manifest (N2).

**K8 A `<capabilities>` change.** Mark **O**. D1, D10.
Director: capabilities live in the driver file and are read at load; a change needs the owner to reboot the controller from System Manager, and answering "restart Director" does not load it (HOUSE). Risk: an update that leaves Navigator without the new capability. Handling: **O** bundle all capability changes into rare releases, say so in the release notes; **A** the driver detects a mismatch (a variable records the shipped capability hash against the one it was loaded with) and shows "Reboot controller to finish update". Lua-only releases take effect at once.

**K9 The surround list is a capability.** Mark **F**. D1, D7, N3.
Situation: Denon's list is 33 entries mixing in tone and Quick Select (behaviour spec B5); ours is the real modes. Director: ids and names ride in the capabilities XML [FUND 26.5_jumpstart/_3-Configuration]; programming saves a choice. Risk: a missing or misnamed mode cannot be fixed without a reboot; renumbering corrupts saved programming. Handling: **F** ever renumbering or deleting; **A** ship the full superset of modes this model can ever report at 1.0 with permanent ids, and answer the ones a stream does not allow with a log line and no state change (the receiver picks decoder names per stream, differential G12).

**K10 Adding a proxy later.** Mark **F**. D1.
Situation: a Bluetooth `media_player` (D1) or Zone 3 proxy wanted after 1.0. Director: an updated driver has no proxy device for the new proxy [FUND 14/_2]. Handling: **F** in an update; a new proxy needs a new driver file and name, so D1 is final at 1.0.

**K11 Adding connections later.** Mark **O**. D1.
Situation: a future HDMI input or output wanted. Director: adding is allowed, changing or removing is not [FUND 14/_2]; counts in `audio_consumer_count` etc. must equal the connections [PP 19_receiver_capabilities/_1-AUDIOCONSUMERCOUNT, _21, _22, _2]. Risk: a new connection is unbound until the dealer binds it, and the count is a capability (reboot, K8). Handling: **O** reserve connection ids now (N4); never use hidden "spare" counts.

**K12 Properties, variables, events, conditionals.** Mark **F** for removal, **A** for additions. D4, D5, D7.
Director: adding is safe; removing, renaming, retyping or changing an id breaks programming; property values persist with the project, so retyping a property loses them [FUND 14_updating_released_drivers/_2]. Variables added after `OnDriverInit` may lose their programming at a Director restart [API 36_variable/_1-AddVariable]. Handling: **A** create every variable in `OnDriverInit` with explicit numeric ids, never from receiver state (no "one variable per discovered input"); ids never reused; **F** deleting or renaming; a retired setting keeps its variable and event and reads "Unsupported".

**K13 Auto update and the `jit` attribute.** Mark **F**. D10.
Situation: the driver is private, not in Control4's online store. Director: the update agent only touches store drivers the dealer opted in [FUND 14_updating_released_drivers/_1-UPDATINGRELEASEDDRIVERS]; switching between PUC Lua and LuaJIT destroys the instance and temporarily loses properties and state [FUND 14/_2; FUND 7_driverworks_and_luajit/_1-OS3LUAJIT]. Handling: **F** `auto_update` tags and any later change of the `jit` attribute; decide it at 1.0 and keep the Lua 5.1-clean and JIT-safe. Updates are Composer's Update Driver, in place.

**K14 The minimum OS.** Mark **A**. D10.
Director: `DYNAMIC_LIST` command parameters start at 3.3.0 [FUND 9_commands/_1-COMMANDS]; the slider throttle is OS 3 [PP 116/_4]. Proposal: **A** declare 3.3.0 for the first reason (N5).

## 3. Rooms and power

**K15 Room on and room off.** Mark **A**. D5, behaviour spec P1-P3.
Situation: Room A picks a source: Director sends `CONNECT_OUTPUT` for output 4000, then `SET_INPUT` (input binding, optional output, path list) [PP 21/_3, _44]. Risk: the two arrive together, `SET_INPUT` before the receiver is up (bursts within milliseconds seen on another AV device). Handling: **A** keep the desired state per zone, power the zone, wait the post-power pause (D5), apply the **latest** input, read back power, input, volume and mute, one retry if the receiver reports the zone off (P3). **F** applying an input after the room has since gone off. On room-off (`DISCONNECT_OUTPUT` for the output [PP 21/_5-DISCONNECTOUTPUT]) a pending "on" is cancelled and nothing queued for that zone survives; plain `OFF` is not a room-off (K24).

**K16 Two rooms, one receiver (main and Zone 2).** Mark **A**. D1, D5.
Situation: Room A uses output 4000, Room B output 4001. Director: each room's endpoint is its own output binding; commands carry the output id [PP 21/_44, _49]. Risk: a command without an output id; Zone 2 asked for an input it cannot play (the receiver refuses: log, no state change, the room keeps its path); the one queue making Room B's volume wait behind Room A's input change. Handling: **A** treat the output id as mandatory, default main with a log line when absent; one queue, but volume steps coalesce per zone and bypass the post-input pause of another zone.

**K17 One zone off while the other is on.** Mark **O**. D5, D9, N6.
Situation: Room A off, Room B still listening on Zone 2. Risk: standby of the whole unit kills Room B; the opposite, leaving the receiver on with both zones "off", burns power. Handling: **A** `ZM OFF`/`Z2 OFF` per zone, never whole-unit `PW STANDBY` when another zone is on. **O** property `Standby When All Zones Are Off` (default Off, because the receiver's own auto-standby, D7, covers it) and `Turn Receiver Off` action. The tuner goes off with the main zone (behaviour spec P5).

**K18 Audio to the receiver, video elsewhere (the house).** Mark **F**. D1, N7.
Situation: Room A's sound goes through the receiver, whose HDMI output feeds a sync box and a projector, the room's video endpoint. Director: pathing walks the connections the dealer bound; a room's volume and video devices can differ [API 36_variable/_12-ListofRoomVariables]. Risk: if the receiver declares an HDMI output bound to the sync box, pathing routes video through it and `SET_INPUT` also picks video; if it declares none, only audio is routed here. Either shape is frozen at 1.0 (K11). Handling: **F** the driver selecting, powering or routing the sync box or projector (PP 116/_1); **F** reporting video input state it does not know. **O** the Documentation tab shows the wiring; the contract must choose (N7).

**K19 Slider and mute.** Mark **A**. D4, D5.
Situation: the OS 3 slider sends volume commands about every 750 ms by default; a driver may lower it with `throttled_vol_ms_rate` [PP 116/_4-OS3NAVIGATORUIANDVOLUMECONTROL]. Risk: that capability is a capability (reboot to change, K8); too low floods the queue (D5 allows 100 ms). Handling: **A** declare it once at 1.0 (proposal 250 ms: the page recommends nothing below 200); `SET_VOLUME_LEVEL` goes through the D4 mapping; coalesce to the latest; declare both `has_discrete_mute_control` and `has_toggle_mute_control` and derive `MUTE_TOGGLE` from the known state, never optimistic [PP 19/_11, _15; PP 21/_12-_14].

**K20 Volume from Navigator, programming and the remote.** Mark **A**. D3, D4.
Situation: three writers; the receiver's remote also moves the volume. Director: a hold is `START_VOL_UP`/`STOP_VOL_UP` (and down), pulses are `PULSE_VOL_UP/DOWN`, a level is `SET_VOLUME_LEVEL`; each carries the output [PP 21/_36, _37, _49, _63, _64, _77, _78]. Risk: a lost `STOP` leaves a ramp running; the `SET_VOL_UP` page carries another command's heading, so its parameters are unreliable. Handling: **A** ramps are driver-side repeated steps with a hard cap in time and at the Max Volume (D4); a Director restart or a link loss ends them; feedback to Navigator comes only from the receiver's `MV` lines (D3); programming's discrete set goes through the same queue and mapping.

**K21 Room default volume and the 100 % cap.** Mark **A**. D4.
Situation: rooms carry default-volume settings (room variable names in [API 36_variable/_12-ListofRoomVariables]) that the room applies on turn-on (ASSUMED; check C4). Risk: a dealer sets 100 % and the receiver goes to +18 dB (the stock bug, D4). Handling: **A** nothing goes above the Max Volume property (default 0 dB), so 100 % stops there. The level is the receiver's `MV` number (owner, 2026-12-09, #18), and the documentation says so.

**K22 Linked rooms.** Mark **A**. D5.
Situation: rooms linked for volume, mute, room-off or selections (room variables `Volume_Linked`, `Mute_Linked`, `RoomOff_Linked`, `Selections_Linked`, `Linked_Room_List` [API 36_variable/_12]). Director: the room drives each linked room's device itself (ASSUMED). Risk: two `DISCONNECT_OUTPUT` for one zone, or a mute applied to both zones from one room. Handling: **A** obey each command for its output id; repeated identical commands are idempotent; no linking logic in the driver. Check C5 whether a linked-room off sends one or both disconnects.

**K23 Powered on by the receiver's own remote.** Mark **F**. D3, D9.
Situation: the receiver's own remote switches a zone on while Room A is "off". Director: unsolicited AV notifications do not move the room; pathing is not re-run [PP 116/_1]. Handling: **A** truthful `ON` notification for the device row (K24), variable, and event "Zone power changed"; **F** switching the zone off, or any room, to "fix" it.

**K24 Plain `ON` and `OFF` commands.** Mark **A**. D1, N8.
Situation: Composer lists device commands of the receiver proxy, and the stock driver ignores plain `ON`/`OFF` (behaviour spec P1) while the docs say these exist for the device-row display [PP 21/_25, _26]. Risk: a dealer's "Receiver: Off" script does nothing; obeying it could cut another room. Handling: **A** log and ignore as the stock driver does, but provide discrete `Zone Power On/Off` and `Receiver Standby` commands for programming (D7) and say in the Documentation tab; `ON`/`OFF` notifications follow receiver state only. Decision N8 confirms.

## 4. Programming

**K25 Names that scripts refer to are renamed or removed.** Mark **F**. D7.
Situation: a release tidies a command, list value, variable, event or conditional name. Director: saved programming holds what the driver declared; removal or rename breaks it [FUND 14/_2]. Handling: **F** per section 8; a wrong spelling stays and gets a better description.

**K26 `DYNAMIC_LIST` values when the receiver changes.** Mark **F** (changing values). D7, N9.
Situation: the owner renames "Game" on the receiver, hides an input, or changes the speaker layout (channel-level list). Director: `GetCommandParamList` is asked when Composer builds the command; the list is not saved with it; whether programming stores the text or an index is UNKNOWN (EQ presets are index-based [PP 8.6_avswitch_proxy_nav_eq]; C6). Risk: items vanish or reorder and saved choices point elsewhere or nowhere. Handling: **A** the list is a fixed superset in a fixed order built from our own keys, never from receiver state, and works while the receiver is offline; **F** removing, reordering, or renaming an item because the receiver says it is absent; **A** an item the receiver cannot take logs once and is a no-op; receiver-side names go to variables only.

**K27 Event floods.** Mark **A**. D7.
Situation: one input change makes the receiver push surround mode, audio format, input mode, MultEQ and volume lines in a burst. Risk: a dozen events within 100 ms; programming that reacts to each runs mid-change. Handling: **A** fire an event only when the stored value changed; hold the events of one burst until the line stream has been quiet for a short settle time (property, default 300 ms); one event per setting per burst, last value wins.

**K28 The status dump at connect.** Mark **A**. D6, D7.
Situation: every (re)connect reads all settings. Risk: variables go from "Unknown" to values and "changes" events fire for all of them, so every network blip runs the dealer's programming. Handling: **A** the first read after a connect fills variables silently and only differences from the last known good value fire events; the first-ever read fires nothing.

**K29 Loops between programming and feedback.** Mark **A**. D3, D7.
Situation: script A "when Dimmer changes, set ECO", script B "when ECO changes, set Dimmer". Director detects no cross-script loops. Risk: endless telnet traffic. Handling: **A** skip a set when the receiver-reported state already equals it (D3: for settings the receiver cannot report, always send), echo lines from our own command do not fire a "changed" event twice; **A** circuit breaker: more than N sets of one setting within a minute (property, default 20) are dropped with a log and a variable `Last Warning`. **F** muting events for our own commands: an event means "this changed", whoever changed it.

**K30 Settings applied to a receiver in standby.** Mark **F**. D8, D9.
Situation: a script sets Dynamic EQ at 3 a.m. while the receiver is in standby. Risk: the receiver may refuse or wake; waking it is a surprise power change. Handling: **F** powering the receiver to apply a setting, and **F** queuing the setting for replay at the next power-on; log "not applied: receiver in standby". **O** `Apply When Zone Turns On` is a later feature, not v1.

**K31 Conditionals with unknown state.** Mark **A**. D3, D7.
Situation: a conditional "Surround mode is Dolby" evaluated while the link is down or before the first read. Director: calls `TestCondition` with the conditional name [FUND 10_conditionals/_4-USINGTHETESTCONDITIONFUNCTION]. Risk: "is not X" true on unknown state fires "else" branches. Handling: **A** unknown evaluates false for every comparison including "is not", and the variable reads "Unknown"; static XML conditionals for the frozen list (K9, K26), dynamic ones only for features that depend on dealer properties.

**K32 Variable types and units.** Mark **F**. D4, D7.
Situation: volume as dB then as percent; bass raw `44-56` then -6..6. Risk: retyping breaks conditionals (K12). Handling: **F** changing; **A** decide once: volume in dB as FLOAT with the D4 percent beside it, tone in dB (behaviour spec D3), booleans as BOOL, list settings as STRING of our own keys [API 36_variable/_1-AddVariable].

## 5. Project lifecycle

**K33 Controller or receiver replaced, address changed.** Mark **O**. D2.
Situation: new controller, or DHCP moves the receiver; SDDP rediscovery needs multicast, which VLANs break. Risk: the driver talks to a second receiver now at the old address. Handling: **A** on connect read the serial or MAC and compare with the stored identity; a mismatch (another unit, or another model: model lists are frozen to the X2600H, K9) is not adopted and no setting is written; **O** `Use This Receiver` (adopts and stores) and a manual address property (D2) for cross-VLAN. **F** following a different receiver silently.

**K34 Persisted data and project restore.** Mark **A**. D2, D3.
Situation: what to remember, and a `.c4p` restored from backup. Director: properties and persisted values (`PersistSetValue`, OS 2.10.0 on) are saved with the project and come back on restore; runtime facts such as last power should not be stored [FUND 24_persisting_driver_data/_1; API 26.5_persistence/_4-PersistSetValue]. State stays Unknown until the receiver speaks. Handling: **A** store: schema version, receiver identity, the "this setting is optimistic" last-commanded values (D3 exceptions only), and nothing secret (D8 has no credentials). Key names are frozen (section 8).

**K35 Director restart in the middle of a change.** Mark **A**. D5, D6.
Situation: a ramp, an input change or a power-on is in flight when Director restarts. Director: the driver instance is rebuilt; the queue is gone. Risk: a room Director thinks is on may be off, or the reverse (ramps are driver-side and simply end). Handling: **A** read all state at start, send nothing; **F** replaying the last desired state or the last command. Whether Director re-issues room selections after a restart is C7.

**K36 Receiver offline at Director start, or power lost.** Mark **A**. D6, D9.
Situation: receiver in standby with network control off, powered off at the wall, or rebooting after a firmware update. Director: commands sent to an unreachable device fail; a driver must detect loss itself with a heartbeat and handle commands meanwhile [FUND 23/_1]. Risk: a command applied hours later when the receiver wakes; notifications invented while offline. Handling: **A** properties say "Offline", variables "Unknown"; desired state kept for a short bounded time only (property, default 10 s) and then dropped; no `ON`/`OFF` notification invented; reconnect with backoff (D6). **F** indefinite queueing.

**K37 Network control in standby is Off.** Mark **O**. D9.
Risk: with network standby off, Room A cannot wake the receiver and the driver looks broken. Handling: **O** a dealer-visible property that reflects the receiver's value, with help text that Off means Control4 cannot wake the receiver; changing it is a click, never silent (D9). **A** status "Receiver in deep standby" when the socket is refused but the host answers ping [API 23.5_ping/_1-CREATEPINGCLIENT].

**K38 Delete and re-add RealAVR.** Mark **F**. D2.
Situation: a dealer fixes a problem by deleting the device. Risk: programming and room endpoints are lost. Handling: **F** delete-and-re-add as a remedy; every fix is an in-place update, and the Documentation tab says so.

## 6. Navigator UI and Composer

**K39 Watch and Listen sources, and the built-in inputs.** Mark **O**. D1, N10.
Situation: Navigator offers a room the sources the dealer bound; internal sources (Tuner, HEOS Music, Bluetooth, Phono, Media Player) have no device behind them. Director: the tuner proxy gives Listen a radio source [PP 26_tuner_protocol_notifications/_1-INPUT_CHANGED]; HEOS and Bluetooth have none because D1 drops the `media_player` proxy (K10). Risk: no one-tap way to listen to HEOS Music from Navigator; only through programming or the receiver. ASSUMED. Handling: **O** a `Select Input` programming command with the fixed list (K26) and a Documentation note; decision for the owner (Q2).

**K40 What the stock receiver UI shows.** Mark **A**. D1, D4.
Situation: with the right capabilities the receiver proxy offers volume and mute, input, a surround picker, tone and loudness controls [FUND 12_capabilities/_1-CAPABILITIES; PP 19]. Handling: **A** declare exactly what we implement: discrete volume and mute (D4), up/down volume, discrete input, discrete surround select, loudness only if mapped (differential D5), no balance (`has_discrete/up_down_balance_control` absent; behaviour spec V7); send the matching notifications only from receiver lines (D3). **F** declaring a capability we only half implement (dead Navigator controls).

**K41 Tone and EQ screens.** Mark **A**. D7.
Situation: Navigator's EQ panel is documented for the Amplifier and AV Switch proxies only, not the receiver [FUND 27_proxy_specific_info/_10-AMPLIFIERNAVEQ]. The page for `SET_BASS_LEVEL` lists no level parameter while the treble page has one [PP 21/_43-SETBASSLEVEL, _47-SETTREBLELEVEL]. Handling: **A** accept both shapes, map dB to the receiver's tone range, keep tone in Programming; a Navigator EQ screen would need another proxy, so never after 1.0 (K10).

**K42 Tuner.** Mark **A**. D1.
Situation: AM/FM through the `tuner` proxy. Director: after `INPUT_CHANGED` with band type, min, max and spacing the driver must send `CHANNEL_CHANGED`; ids 3000/3001 mean AM and 3002/3003 FM in Navigator [PP 26/_1]; capabilities `preset_count`, `has_discrete_preset`, `has_feedback` [PP 25_tuner_capabilities]. Risk: those four antenna ids share the 3000-3099 audio-input range with the receiver's own inputs (K11). Handling: **A** reserve 3000-3003 for the tuner and number the receiver's inputs apart (N4); the preset count (56 on the stock driver, behaviour spec B6) is a capability, frozen; band limits (ASSUMED regional) come from the receiver; the SDK pages disagree on the antenna ids (C9).

**K43 Composer naming and the Documentation tab.** Mark **A**. D7.
Situation: dealers search by name. Handling: **F** custom Navigator UI in v1; every extra is a command, event, variable, conditional, property or action. **A** commands named by function with the zone as a parameter, grouped by sort order; documentation file declared in the driver XML [XML 15_common_xml/_70-documentation; FUND 26_markdown_driver_documentation].

## 7. OS 3.x versus 4.x

**K44 What differs.** Mark **A**. D10.
OS 3 LuaJIT fails on invalid escape sequences and on code that relies on table order [FUND 7/_1-OS3LUAJIT]: list and surround order never depend on `pairs`. OS 4.0 removed low-level ciphers from `C4:Encrypt`, deprecated `GetText` and reworked UDP and sockets away from LuaSocket [API 3_whats_new/_7-WhatsNewin400]; none of these is used. 4.1 non-binding connections and 4.2 `GetDriverConfigInfoById` are not used [API 3_whats_new/_5-WhatsNewin420]. Handling: **A** one code path, the Control4 network API only, any OS 4 API behind an exists-test, no `require` of unpackaged code. The date-versioned Composer's rendering of `DYNAMIC_LIST` and the Documentation tab is C8.

## 8. What can never change after 1.0

1. The file name `realavr_x2600h.c4z` and the driver name (K5, K10).
2. Proxies `receiver` (5001) and `tuner` (5002) and their binding ids; no Bluetooth `media_player` unless it ships at 1.0 (D1).
3. Every connection id, type, class and count: outputs 4000 (main), 4001 (Zone 2), the network binding, the room connection 7000, video and audio input ids, the tuner's 3000-3003 (K11, K42).
4. Every `<capabilities>` entry, including `throttled_vol_ms_rate`, `preset_count` and the surround ids and names; each later change needs the owner's reboot (K8, K9, K19).
5. Event ids and names; variable ids, names and types; conditional ids and names; command names, parameter names and every `LIST`/`DYNAMIC_LIST` value text (K12, K25, K26, K32).
6. Writable property names, types and ranges; persisted key names and the schema key (K12, K34).
7. The script's `jit` attribute; the absence of `SINGLETON_ID`, `<replaces>` and `auto_update` (K5, K6, K13).

Free to change: Lua, descriptions, documentation, read-only property rows, added commands, variables, events and conditionals.

## 9. Checks that remain (one short sitting each, on the owner's controller)

| Id | Question | Settles |
| --- | --- | --- |
| C1 | Does a `<capabilities>` change need a controller reboot on this Composer Pro and OS? | K8 |
| C2 | What do `MUTE_CHANGED` and `LOUDNESS_CHANGED` mean with two outputs (no output parameter documented)? | K16, K19 |
| C3 | What happens to the first telnet client when a second one connects? | K2 |
| C4 | Does a room apply its default volume on room-on, via `SET_VOLUME_LEVEL`? | K21 |
| C5 | Does room-off for linked rooms send one or two `DISCONNECT_OUTPUT`? | K22 |
| C6 | Does Composer save a command's list value as text or as index? | K26 |
| C7 | Does Director re-send room selections after a restart? | K35 |
| C8 | How does the date-versioned Composer render `DYNAMIC_LIST` and the Documentation tab? | K44 |
| C9 | Which tuner antenna ids does Navigator read as AM and FM (the SDK pages disagree)? Stage 2 put the antennas at 3020/3021 and stage 3 always sends `BANDTYPE`, so the id rule should not apply: check that Navigator shows the band. | K42 |
| C10 | Does Navigator's preset 1 recall `TPAN01` (the stock driver adds 1 to PRESET), and does one notch of the bass and treble controls move `PSBAS`/`PSTRE` by one step (raw 44-56 levels)? | stage 3 (#20) |
| C12 | Bind a wall device's Ambient Light Level (Source) to RealAVR with Panel Follows Room Light On: once the range is learned, does covering and uncovering the sensor step the panel through Dark, Dim and Bright, and after a driver update does the re-bind bring readings back? | #25 |
| C11 | Does the Network tab offer the receiver's SDDP entry to RealAVR, and after binding it and a forced address change (DHCP renew) does the driver reconnect by itself? | stage 3b (#21) |

## 10. New decisions the contract needs

- **N1** Duplicate-device rule (K6). **N2** A frozen-surface manifest checked in CI (K7). **N3** The surround superset and its permanent ids (K9). **N4** The connection-id map: outputs, inputs, tuner ids, reserved spares (K11, K42). **N5** Minimum OS 3.3.0 and its reason (K14). **N6** Whole-unit standby policy and its property (K17). **N7** Whether the receiver declares HDMI video connections (K18). **N8** Plain `ON`/`OFF` handling (K24). **N9** Command lists are fixed supersets, never from receiver state (K26). **N10** How built-in inputs are chosen from Navigator (K39).

## Questions for the owner

1. **Video through the receiver (N7).** In Room A, should Control4 treat the receiver as part of the video path (the receiver's HDMI output bound to the sync box) or as audio only, with video going source to sync box directly? This decides the connections and cannot change after 1.0. Which does the house use today?
2. **HEOS Music and Bluetooth from Navigator (K39, D1).** Do you pick HEOS Music or Bluetooth from the Control4 app, or only from the receiver and your phone? Dropping the Bluetooth tile (D1) is final at 1.0.
3. **Standby policy (N6).** With both zones off, should RealAVR put the receiver in standby, or leave it to the receiver's auto standby?
4. **Network control in standby (D9).** Is it on today? If off, Control4 cannot wake the receiver; should RealAVR only say so, or offer a one-click switch?
5. **The slider (K19, K21).** Is 250 ms between slider steps acceptable (it is frozen at 1.0), and what should 100 % mean in the main room (D4: 0 dB by default)?
6. **Plain ON/OFF (N8).** Do any of your scripts use the receiver's own "On" or "Off" command? If so we make them work as whole-unit power; if not they stay ignored as in Denon's driver.
