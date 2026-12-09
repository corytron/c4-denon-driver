# Edge cases: the receiver side

Status: research, 2026-12-08. Input to the v1 contract ([`design.md`](design.md), D1-D11). Receiver 10.0.2.170 in examples is a placeholder.

**Labels.** **DOC** = a Denon document (URL given). **OBS** = observed by others (URL given). **ASSUMED** = reasoning, nothing found. The official X2600H protocol sheet was never retrieved ([inventory](research/denon-protocol-inventory.md) §13), so any wire fact that comes only from the FY17/FY21 sheets is "DOC (neighbour model)". Behaviour on error is almost never documented by Denon: where a case says "silent", that is ASSUMED unless noted. Every ASSUMED row is a hardware check at the end.

**Handling codes.** **A** = automatic. **O** = offered (a property, an action or a Composer message the dealer or owner sees). **F** = forbidden without an explicit click.

**Sources used.**
- S-HA: Home Assistant denonavr page, <https://home-assistant.io/components/denonavr> (telnet gives live updates; one connection per receiver).
- S-OH: openHAB Denon binding thread, <https://community.openhab.org/t/denon-marantz-2-0-binding/37952/55> (only one active telnet connection; a second client gets "actively refused").
- S-DN: Denon owner's manuals of sibling models (same family wording for ECO, Auto standby, HDMI Control, Network Control), e.g. <https://manuals.denon.com/avrx2800h/na/en/HJWMSYqdgglnxg.php>. The X2600H manual itself was not read; **check the X2600H page of manuals.denon.com** for each DOC claim before the contract cites it.
- S-INV: [`research/denon-protocol-inventory.md`](research/denon-protocol-inventory.md) §2 (transport), §4-§10.

## 0. Wire facts every case leans on (from S-INV §2)

- One telnet connection; commands end in CR; at least 50 ms apart; 1 s after `PWON`; a reply to `?` is due in 200 ms; an event within 5 s of the change (DOC, neighbour model).
- Panel, remote and app changes are pushed in the same format as commands (DOC). A `?` is answered for every command that has an event.
- Input change fans out: `SI`, then `CV*`, `MS` (twice), `PS*`; unchanged values send nothing.
- Receiver replies to an invalid command are **not documented**. Receivers of this family are generally reported to answer nothing (ASSUMED; the denonavr library has no error-line handling for telnet, which is weak OBS).

## 1. Power and standby

**R1. Network control off in standby.** Receiver: with the "Network Control" setting off (older docs: "Network Standby"), the network module sleeps in standby. DOC neighbour (S-INV §2): network commands are then ignored in standby. Wire: `PWON` is not acted on; the TCP connection may close, or stay open and mute (ASSUMED). Naive risk: the room never turns on, the driver retries `PWON` forever, or reports "offline" and the room UI shows a failed source. Handling: **O** a read-only property "Network Control In Standby" read back from the receiver where it can be read (HTTP, HW check), a Composer message "Receiver is in standby and network control is off: it cannot be woken", and a dealer action that never writes the setting silently. Never set it without a click: **F** for the silent write the stock driver does at first poll (behaviour spec C6). Touches D9, D2.

**R2. ECO mode.** Receiver: ECO On/Auto/Off lowers power use and dims the display; Auto reacts to volume (DOC S-DN, sibling). Some manuals say power-on resets ECO to Off, others "last" (S-DN, conflict). Wire: `ECO?` answers `ECOON/ECOAUTO/ECOOFF`; possible event on power-on (ASSUMED). Naive risk: ECO cycles by IR code and drifts; or the driver caches it from a previous session and shows the wrong value. Handling: **A** read `ECO?` after every power-on and after reconnect; set only on dealer/programming request (**O** action with a parameter). Touches D7, D3.

**R3. Auto standby fires.** Receiver: after 15/30/60 min of no signal (DOC S-DN sibling), shows "Auto Standby" and goes to standby; a separate Zone 2 timer exists (inventory §4). Wire: `PWSTANDBY` push; the zone events follow (ASSUMED: `ZMOFF`, `Z2OFF`). Risk: the room is mid-use (music from the tuner is "signal"; silent video may not be) and C4 believes the room is on; a naive "retry on" (P3) then fights the receiver. Handling: **A** report receiver truth (room source stays selected, outputs show off); do not auto-retry power-on except once inside the 15 s after our own on command. **O** a property "Auto Standby" (read back, set on dealer request; never by default). Touches D3, D7.

**R4. Whole-unit standby vs. zone off.** Receiver: `PWSTANDBY` puts all zones off; `ZMOFF` turns the main zone off while Zone 2 may stay on; the unit then reports `PWON` with `ZMOFF` (ASSUMED, matches inventory §4 and HA OBS). Risk: treating `PWON` as "main zone on", or the last-zone-off not meaning standby (the unit stays awake, ECO applies, not "standby"). Handling: **A** keep per-zone state from `ZM`/`Z2` and unit state from `PW`; main room "on" means `ZMON` and `PWON`. Room off sends `ZMOFF`; only **O** (action "Receiver standby") sends `PWSTANDBY`, because Zone 2 or a HEOS group may be running. Touches D3, D1.

**R5. The receiver boots.** Receiver: from standby the unit takes seconds before answering fully; the sheets say wait 1 s after `PWON` (DOC neighbour). Wake from complete power loss is longer (HEOS module can take tens of seconds, ASSUMED). Wire: TCP connect ok, commands lost or `?` unanswered. Risk: commands queued during boot are dropped; stock driver P3 retry compensates. Handling: **A** D5's 1 s pause, then re-query `PW? ZM? Z2? SI? MV? MU?` rather than assume, one retry of the zone-on if the receiver answers off (keeps P3); a property "Power-on Settle (s)" is **O**. Touches D5, D6.

**R6. Power loss and brown-out.** Receiver: cold start, front-panel settings kept, volume may return to a stored default or last value (ASSUMED), network-control may revert nothing. Wire: TCP RST or silence, then a fresh `PWSTANDBY` or `PWON` after boot. Risk: half-open socket (see R9) lets the driver think the receiver is still on; a cold start can come back at a loud level. Handling: **A** treat reconnect as full resync (never replay a remembered volume); if a room was on before the loss, do **not** switch it back on (**F** without the room's click: no surprise power changes). Touches D3, D6.

**R7. Front power button, remote, app.** Receiver: any local actor changes power; events are pushed (DOC). Risk: driver ignores events it didn't command, or fights them. Handling: **A** state follows events; a room turned off locally goes to "disconnected" for the proxy without sending a command back. Touches D3.

**R8. The receiver wakes itself.** Receiver: HDMI CEC (HDMI Control), HEOS playback, AirPlay, Spotify Connect, Bluetooth connect, Quick Select via app turn the main zone or a zone on (OBS/DOC S-DN sibling for HDMI Control; others ASSUMED). Wire: `PWON`/`ZMON`/`SI...` pushed with no command from us. Risk: Control4 thinks the room is off, so room off sequence never runs; volume jumps (an app start can restore a high level). Handling: **A** report the on state and the input to the proxy; **O** a property "Room Follows Receiver" (default: report only, do not create room state in Control4). Never send `ZMOFF` on our own because "the room is off" (**F**). Touches D3, D1, new decision needed (see Q1).

## 2. The connection

**R9. Half-open TCP.** Receiver: power cut or network module hang leaves the controller's socket open; no keep-alive exists (inventory §2). Wire: no data, no RST. Risk: driver waits forever, state stale. Handling: **A** D6: heartbeat `PW?` after 30 s silence, lost after 2 misses, reconnect with backoff; also enable TCP keep-alive if the C4 API offers it (HW/SDK check). Touches D6.

**R10. A second telnet client.** Receiver: one connection only (DOC neighbour; OBS S-HA, S-OH: a second client is "actively refused"). Which client wins (new or old) is OBS-ambiguous across families: S-OH says refused, other reports say the old one starves (inventory §13.4). Wire: our connect is refused, or our socket silently goes quiet while the Denon app/HA/stock driver holds it. Risk: the driver "reconnects" every 5 s and steals the socket back and forth with another client, making both flap. Handling: **A** after N refused connects stop fast retries and slow to 60 s with a Composer status "Port 23 in use by another client"; **O** an action "Take over now" that retries immediately; never loop faster than D6. **F** to kill another client by any means. A plain status property "Other client detected" is **O**. Touches D2, D6, D11 (stock driver left installed is the usual cause).

**R11. DHCP change.** Receiver: new address after lease loss. Wire: our socket dies; connect to the old address times out or reaches a different host. Risk: forever retry on a stale address; a different device at that address answers on 23 (risk of sending commands to it). Handling: **A** D2: re-discover by SDDP before every Nth retry; accept a new address only if the model and the MAC/serial from `VIALL`-style reads equal the remembered identity (see R38); **O** property "Receiver Address" override. Touches D2.

**R12. Firmware update.** Receiver: update from the receiver's own menu or app; the unit reboots, network drops for minutes, and the front shows "Update". The update may also run as a background download without reboot (ASSUMED). Wire: disconnect, silence, then connect refusals during reboot. Risk: driver spams commands at a partly started receiver. Handling: **A** D6 backoff; after reconnect a full resync. Never offer or trigger update (D8): **F**. A **O** note "Firmware changed" when the version read differs from the last one. Touches D6, D8.

**R13. The network module restarts alone.** Receiver: the module can reset (Wi-Fi/ethernet link drop, HEOS restart) while the amplifier keeps playing (OBS: S-OH reports "receiver offline" blips, ASSUMED cause). Wire: connection drops, receiver is on and playing. Risk: driver tells the room the receiver is off. Handling: **A** on connection loss do **not** change room power state; mark the proxy unavailable only; resync on reconnect. Touches D3, D6.

**R14. Malformed or partial lines.** Receiver: long events (135 bytes max, DOC neighbour) can arrive split across TCP segments; events can interleave with replies (DOC note A). Risk: parsing a half line as a whole (e.g. `MV8` read as 8). Handling: **A** a line buffer by CR; discard an unknown line; log at debug; never act on a line without its terminator. The 25-character parameter limit applies to sends: reject longer ones. Touches D5.

**R15. Event floods.** Receiver: an input change emits `SI`, many `CV*`, two `MS`, `PS*`, `MV` ... within 1-2 s (DOC neighbour). Risk: the driver fires "surround changed" twice, or tells the proxy a transitional mode; each event tripping a programming trigger. Handling: **A** per-variable change detection (fire only on change), settle window (default 300 ms, a **O** property) before firing mode-changed after the second `MS`. Never reply to an event with a query storm. Touches D3, D5.

**R16. Replies lost under load.** Receiver: a `?` replies within 200 ms only when not busy; a busy unit (just woken) may drop it (ASSUMED). Handling: **A** one re-ask after 1 s, then wait for the next event; never more than D5's rate. Touches D5, D6.

## 3. Settings changed on the receiver

**R17. Input renamed on the receiver.** Receiver: setup menu "Source Rename" changes the display name only; the telnet code (`SIGAME`) stays. Wire: nothing sent on rename (ASSUMED); the name is readable through HTTP AppCommand0300 `GetSourceRename` (OBS S-INV §6). Risk: Composer lists names from a static list and shows a stale name; or the driver renames the proxy input and breaks bindings. Handling: **O** a read of names into a read-only property (a text list) on dealer demand; never rename Composer bindings automatically (**F**). Touches D2, D1.

**R18. Input hidden, deleted or "assigned" differently.** Receiver: the Source Select menu can hide inputs (not shown in the receiver's list) and Input Assign remaps HDMI/analog to inputs; AUX3-7 appear only when "Additional Source" is on (inventory §6). Wire: `SI` to a hidden input is ignored (ASSUMED) or accepted. Risk: the room says it selected an input the receiver refused; the proxy shows the old input. Handling: **A** report input only from `SI` events; if a set command is not echoed within 5 s, post a Composer message "Input X not accepted by the receiver (hidden or disabled?)" (**O**). Never re-send in a loop. Touches D3, D5.

**R19. Speaker configuration changed.** Receiver: Setup → Speakers changes which channels exist; `CV?` returns a line per existing speaker ending `CVEND` (DOC neighbour). Wire: next `CV?` has a different set; channel set commands for a missing speaker are ignored (ASSUMED). Risk: the driver exposes a fixed list of channel levels in Programming; events fire for non-existent channels; stale values. Handling: **A** the channel-level variables are created per `CV?` result at each connect and after any `CV*` push with a new channel; absent channels read "n/a". Programming lists stay static (Composer cannot change dynamically after load); a conditional on a missing channel is false. **O** a Composer message "speaker layout changed" on diff. Touches D7, D1.

**R20. Amp assign changes.** Receiver: Setup → Speakers → Amp Assign (e.g. 7.1 vs 5.1 plus Zone 2 vs Front B vs Bi-amp). Zone 2 commands require Zone 2 assign; `PSFRONT` requires Front B (DOC neighbour, inventory §4, §8). Wire: `Z2?` is not answered or `Z2ON` is ignored (ASSUMED). Risk: Zone 2 room shows broken; `Z2ON` retried forever; or Front B toggle used in Programming does nothing. Handling: **A** detect "zone 2 unavailable" as no answer to `Z2?` after connect and show it in a read-only property "Zone 2 Available"; do not send zone 2 commands then (**A**). **O** Composer message on change. Touches D1, D7.

**R21. Quick Select contents changed.** Receiver: a Quick Select stores input, volume, surround, tone, options (inventory §7: whether it includes volume is a UI setting). The stock driver exposes recall/store. Wire: `MSQUICKn` recall pushes a burst (see R15); `MSQUICKn MEMORY` overwrites. Risk: store overwrites the owner's preset; recall changes volume to a stored loud level. Handling: recall is **O** (programming action); store is **F** without an explicit confirmation in the action (a parameter "I confirm overwrite"; D7 says it exists). On recall, cap volume to D4's max (**A** if the volume event exceeds the max: send the cap; flagged as new decision, Q2). Touches D7, D4.

**R22. Max volume limit changed.** Receiver: Setup "Volume Limit" (e.g. 70/80/90 or off). Wire: `MVMAX nn` pushed on `MV?` and not reliably when the limit changes (OBS S-INV §3 note, S5); the HTTP limit field. Risk: Control4 100 % maps above the receiver limit, so the top 30 % of the slider does nothing; ramps stall. Handling: **A** read the limit at connect and at every `MV?`; effective top = min(Max Volume property, receiver limit); the proxy level maps onto that. Re-read after a run of rejected volume steps. Touches D4, D2.

**R23. Audyssey re-run.** Receiver: a new calibration changes the MultEQ curve names and available EQ modes; Dynamic EQ and Reference offset may be unavailable without a calibration (OBS/DOC S-DN family). Wire: `PSMULTEQ`/`PSDYNEQ`/`PSREFLEV` replies may change; commands are ignored with no calibration (ASSUMED). Handling: **A** report received values; unsupported commands show no change, with a debug line; **O** do not claim "applied" for D7 settings, only after echo. Touches D7, D3.

**R24. Setup wizard or factory reset.** Receiver: all settings default (network standby off, names, speakers, Audyssey, network may need setup); the unit may fall off the LAN. Wire: connection lost; later an unfamiliar receiver (R38). Risk: stale caches; driver "recovers" and re-writes old values. Handling: **A** never re-write remembered settings (nothing remembered, D3); **O** Composer message "Receiver settings look reset" when the model/firmware is unchanged but `CV?` and network standby differ drastically. **F** to send `SYRST` (D8). Touches D3, D8, D9.

**R25. On-screen menu open while commands arrive.** Receiver: with the setup menu open (`MNMEN ON`), some commands move the cursor or are ignored (ASSUMED; the sheets list `MNMEN?` as readable). Wire: `MNMEN ON` event. Risk: volume/input commands during menu navigation do nothing, retries pile up. Handling: **A** read `MNMEN?` at connect; while on, hold non-volume commands with a short retry window and post "On-screen menu is open". **O** a variable "Menu Open". Touches D5.

## 4. Mode validity

Receiver behaviour for invalid commands is not documented (see §0). Everything below is DOC for which modes exist and ASSUMED for the rest.

**R26. Surround modes depend on the signal.** DOC neighbour (S-INV §7): Dolby, DTS, multichannel modes exist per signal; `MSAUTO`/`MSMOVIE` pick for you. A Dolby decode mode with a PCM stereo source is rejected or falls back (ASSUMED). Wire: no `MS` event or a different mode. Risk: "Set surround Dolby Atmos" claims success. Handling: **A** report only `MS` events (D3). The Composer list is the full list, conditionals compare to the received mode text. After a command with no echo within 5 s post a debug line; do not retry. **O** a variable "Surround Mode (raw)" showing the receiver's exact text. Touches D3, D7.

**R27. Double `MS` report.** DOC (S-INV §3 note): the previous mode is reported before the new one. Handling: **A** R15 settle window; the last one wins. Touches D3.

**R28. Tone control greyed.** Receiver: tone control is unavailable in Direct/Pure Direct (OBS/DOC family S-DN, ASSUMED for X2600H). Wire: `PSBAS`/`PSTRE` ignored, no event. Handling: **A** report the receiver's values only; "Set Bass" with no echo posts a debug note; never say "applied". Tone-on is a parameter action (D7); **O** a note in the action's help text. Touches D7.

**R29. Dynamic EQ with MultEQ off.** Receiver: Dynamic EQ needs MultEQ active (DOC family S-DN, ASSUMED). Handling: **A** as R28, no auto-enabling MultEQ (**F**: one setting must never change another). Touches D7.

**R30. Cinema EQ, DRC, Dynamic Volume, Neural:X, Reference level, loudness.** Receiver: each is valid only with some modes/signals (Cinema EQ with Dolby/DTS modes, Neural:X with channel-based sources, Reference offset only with Dynamic EQ on) (DOC family S-DN, ASSUMED). Handling: **A** all D7 items: set, read back, report "not accepted" on silence. Conditionals offered per item, never grouped. Touches D7.

**R31. Setting commands produce chained events.** Receiver: `SI`, `MS`, `CV` (DOC §0). Risk: Programming "when volume changes" fires on a side effect of an input change (the receiver may retarget volume per input). Handling: **A** each event type independent; no inference. Touches D3.

## 5. Zone 2

**R32. Zone 2 follows the main source.** Receiver: `Z2SOURCE` selects "follow main" (inventory §4). `Z2?` then shows `SOURCE` or the actual input (ASSUMED). Risk: Control4 thinks a different input than the receiver. Handling: **A** report what `Z2` returns; treat `SOURCE` as the main input on the Zone 2 output and label it so. Touches D1, D3.

**R33. HDMI vs. analog limits.** Receiver: Zone 2 can only take analog or certain sources; HDMI-only sources (Blu-ray, Game) are not available for Zone 2 and appear as digital-no-output (DOC family manuals, X-series; ASSUMED for the exact list of the X2600H). Wire: `Z2` to an unavailable source is ignored or rejected. Handling: **A** the Zone 2 input list is a **conditional list**; on silence post "Zone 2 cannot play X (HDMI source?)" (**O**). The driver never routes through the receiver's own "main zone" to work around it (**F**). Touches D1, D7.

**R34. Zone 2 while the main zone is off.** Receiver: Zone 2 works with main off (it is a zone), but the network may wake only partially (ASSUMED). `Z2ON` from complete standby wakes the unit (sheet says Zone 2 power is a power command; behaviour when network standby is off is R1). Handling: **A** per-zone state; main off never implies Zone 2 off. Touches D3.

## 6. Tuner and HEOS

**R35. Band changed on the remote.** Receiver: AM/FM selected with the remote or panel; `TMAN?` and `TFAN` events push (DOC neighbour). Risk: the tuner proxy shows the wrong band. Handling: **A** state from events; the proxy's "input" follows `TMAN`. Touches D1, D3.

**R36. HEOS grouping takes the receiver.** Receiver: a HEOS group controller can change the input to `NET` and stream; leaving the group switches the source (ASSUMED; OBS in HEOS forums). Handling: **A** `SINET` push reported; the driver does not use port 1255 in v1 (D2 only names telnet and HTTP). **O** the HEOS CLI as a later read-only extra (new decision needed, Q3). Touches D1, D2.

**R37. `NET` ambiguity.** DOC (behaviour spec I2): HEOS Music and Bluetooth both report `SINET` (not `SIBT` on every firmware, HW check). Risk: the driver says Bluetooth when HEOS plays. Handling: **A** after `SINET` ask `SI?` and rely on whether `BT` appears; if still `NET`, report "Network" from the receiver; do not remember "last selected" across a reconnect or when the change came from elsewhere. Touches D1, D3.

## 7. Hardware replaced

**R38. Same model swapped.** New MAC, serial, and settings. Wire: same IP possible. Risk: reusing cached names/lists. Handling: **A** read model, MAC, serial on connect (kept in read-only properties, not logged: behaviour spec C5); on a change raise a Composer message "Receiver has changed" and clear caches (**A**). The driver does not rebind (**F**). **O** an action "Accept receiver". Touches D2, D11.

**R39. A different model installed (X2700H or newer, X3800H, AVR-S).** Receiver: a larger command set, different `MS` names, more zones, HDMI 8K; firmware differences (FY21 `MSDOLBY AUDIO-*`) (inventory §7 notes). Handling: **O** a model check at connect: warn if the model string is not X2600H ("driver tested only on X2600H"); **F** to claim features for it. Names unknown to the table pass through as raw text. Touches new decision needed (scope and model lock, Q4), D1 (proxies frozen).

**R40. Firmware generation changes the command set.** Receiver: FY19 firmware updates add commands (e.g. eARC, 8K) but model features stay. Handling: **A** unknown event lines ignored and debug-logged; unknown `MS` text reported raw. Touches D3, D7.

## 8. Backup, restore, moving

**R41. Receiver restored from its own backup.** Receiver: the receiver can save/restore settings (menu "Save/Load" on some models; ASSUMED for X2600H). Result: names, speakers, Quick Selects, Audyssey possibly changed at once. Handling: **A** same as R19-R24: a resync at the next connect; no remembered writes. Touches D3.

**R42. Receiver moved to another room or network.** Receiver: new network, new IP, possibly another C4 project (a second copy of the driver, same MAC). Risk: two drivers on one receiver (R10) or the wrong room's driver bound. Handling: **A** R11 identity check; **O** a "Reset Receiver Identity" action. **F** to bind automatically to a receiver whose identity differs. Touches D2, D11.

**R43. Stock driver still installed.** Receiver: the Denon driver competes for the socket and enables network standby silently. Handling: **O** D11's cut-over: disconnect Denon's driver first (a Composer message when R10 is detected). Touches D11.

## 9. Counts by handling

43 cases. By primary handling: A 31, O 8 (R1, R10, R17, R21, R25 partly, R39, R43, R8 partly), F-led 4 (R6, R24, R38, R42). Nearly every case also carries a secondary O (a Composer message) and about 14 carry an F clause (never write network standby silently, never `SYRST`, never rebind or rename on its own, never kill another client, never re-power a room).

## 10. New decisions the contract needs

1. **D12: receiver-follows policy.** The receiver can wake or sleep itself (R8, R3, R7). State follows it; Control4 never sends power commands to "correct" it except one P3 retry inside 15 s of our own command.
2. **D13: volume on receiver recall.** If a recall or app start sets a volume above the dealer max (R21, R6), do we clamp (send MV) or only report? (Needs an owner answer.)
3. **D14: model and identity lock.** One receiver identity per driver instance (R11, R38, R39, R42).
4. **D15: capability probe at connect.** Zone 2 availability, channel list, volume limit, network control and menu state read at every connect (R19, R20, R22). Dynamic lists stay static in Composer.
5. **D16: "not accepted" reporting.** A set with no echo in 5 s is a debug line and a status property, not a retry (R18, R26-R30).

## Questions for the owner

1. Should a room that the receiver woke itself (HEOS, AirPlay, CEC, Bluetooth) appear as "on" in Control4, or be ignored? (R8)
2. On a Quick Select or app start that sets a volume above your max: clamp it down automatically, or only report it? (R21, D13)
3. Is the HEOS CLI (read-only, for group and now-playing) in scope for 1.0 or later? (R36)
4. Lock the driver to the X2600H, or warn only when another model answers? (R39)
5. Is Zone 2 used? If it is not, Zone 2 can be hidden from the first release's programming surface. (R20, R33)

## Hardware checks (read-only or harmless, one at a time, nothing more than ~1 minute away)

1. With Denon's driver off, open a telnet session from the VM and send `PW?`, `ZM?`, `Z2?`, `SI?`, `MV?`, `MU?`: confirm the replies and the response times.
2. From the VM, send `ECO?`, `STBY?`, `SLP?`, `MS?`, `CV?`: confirm they answer and `CV?` ends in `CVEND`.
3. Open a second telnet session while the first is idle: which is refused, or does the old one go quiet? (R10)
4. Send an invalid-for-now command, e.g. `PSBAS 52` while in Direct: does the receiver echo, error or stay silent? (R26-R30)
5. While in standby with network control on, send `PW?` and `PWON`; watch the time to the first answer and the order of events. (R5)
6. Change the input from the remote and capture the whole burst: `SI`, `CV`, the double `MS`, `PS`. (R15, R27)
7. Select Bluetooth, then HEOS: do both report `SINET`? (R37)
8. Read the max volume (`MV?`) and the limit field over HTTP; see whether `MVMAX` appears. (R22)
9. Send `Z2?` with Zone 2 unassigned vs. assigned (only if the owner tests the Amp Assign menu: needs his hands).
10. Turn the unit off at the front panel and note how the connection ends (RST, silence). (R9, R13)
11. Time from `PWON` (standby, network control on) until the receiver acts on and echoes the next command; and whether it pushes its state (SI, MV, MS, PS…) after power-on by itself. (avrsim boot model, #12)
12. In a room that watches through the receiver and then listens to an audio source through it: which DISCONNECT_OUTPUT outputs Director sends (video only, or video and audio), and whether Zone 2 accepts a half-dB `Z2<nnn>` volume. (#15 review)
13. With the tuner on a known FM station and then a known AM station, one `TFAN?` each: confirm the `nnnn.nn` format the stock driver uses (FM 105.70 MHz = `TFAN010570`, AM 1010 kHz = `TFAN101000`), which reverses INV §10. Read-only. (stage 3, #20)
14. One `VIALL2?`: confirm the model, `S/N.` and `MAIN:` line formats that stage 3b parses. Read-only. (stage 3b, #21)
