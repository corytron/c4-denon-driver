# Denon AVR-X2600H control interface inventory

Research date: 2026-12-08. Web research only; no command was sent to any device.

Scope: every control command the AVR-X2600H (2019 model year, "FY19") is documented or reported to accept over telnet (TCP 23), the HTTP interfaces (`/goform/...`) and the HEOS CLI (TCP 1255).

## 1. Sources and how far they cover the X2600H

The official X2600H protocol sheet exists (Denon file name `AVR-X2600H_X1600H_S950H_S750H_S650H_PROTOCOL_V01_20190729092628626.xlsx`, named in a code comment of the IPSymconDenon project, S8). It is no longer served by Denon and no archived copy could be retrieved. The inventory is therefore built from the two official Denon protocol sheets that bracket the X2600H generation (FY17 before it, FY21 after it), plus reverse-engineered client code and captures.

| ID | Document | Version / date | Models named | URL |
|---|---|---|---|---|
| S1 | Denon AVR control protocol, sheet "COMMAND and RESPONSE list" (FY17 AVR) | Ver.03, last update 2017 (revisions FY17V01 to V03) | AVR-X1400H/S730H, X2400H/S930H, X3400H, X4400H, X6400H | `http://assets.denon.com/DocumentMaster/us/AVR-X6400H_X4400H_X3400H_X2400H_X1400H_S930H_S730H_PROTOCOL_V01.xlsx` (dead on denon.com; read from a web.archive.org copy) |
| S2 | Denon FY21AVR control protocol, same layout | Ver.02, last update 2020-05 (revisions FY21V01, V02) | AVR-X2700H/X2700H DAB/S960H, X3700H, X4700H, X6700H | `https://www.denon.com/-/media/files/documentmaster/denonna/fy21avr_denon_protocol_v02_04062020.xlsx` (dead on denon.com; read from a web.archive.org copy) |
| S3 | Denon AVR control protocol PDF (FY14, 2015) | Ver.06, 2015-06-30 | AVR-X1100W/S700W, X2100W/S900W, X3100W, X4100W, X5200W, X7200W | `https://www.mikrocontroller.net/attachment/343965/IP_Protocol_AVR-Xx100.pdf` |
| S4 | HEOS CLI Protocol Specification | v1.10, 2017-11-20 | all HEOS devices incl. HEOS AVR | `https://cdn.hackaday.io/files/1869467998297664/HEOS_CLI_ProtocolSpecification.pdf` |
| S5 | `denonavr` Python library (ol-iver), `const.py`, `api.py`, `appcommand.py`, `foundation.py` | main branch, read 2026-12-08 | X1000 to X8500H, S650H to S970H, Marantz | `https://github.com/ol-iver/denonavr` |
| S6 | `denonavr` doc `XML_data_dump.txt`: iPhone app captures of AppCommand traffic | captured 2019-08-25 | AVR-X1500H | `https://github.com/ol-iver/denonavr/blob/main/doc/XML_data_dump.txt` |
| S7 | Home Assistant denonavr integration page (telnet single-connection note, supported models incl. X2600H) | current | X2600H listed | `https://www.home-assistant.io/integrations/denonavr/` |
| S8 | IPSymconDenon `DenonAVR.php` (class `Denon_AVR_X2600H`, PS command list) | master | X2600H | `https://github.com/Wolbolar/IPSymconDenon/blob/master/DenonAVR.php` |
| S9 | gist of AppCommand payloads (SetAllZoneVolume, SetPower, GetAllZoneStereo...) | n/a | AVR-X1700H | `https://gist.github.com/dado3212/accd898a3baad68dc3f6e2d98024924c` |
| S10 | denonavr issue 32 (port 8080 vs 80, status via AppCommand, X3500H web on 10080) | 2017-2018 | X4300H, X3500H | `https://github.com/ol-iver/denonavr/issues/32` |

Neither S1 nor S2 lists the X2600H. The X2600H (FY19) sits between them, so a command is rated by what both sheets say about the 2x00 class column (X2400H in S1, X2700H in S2).

Confidence labels used in every table:

- **V-both**: present for the X2400H column in S1 and the X2700H column in S2. Very likely true for the X2600H.
- **V-S2** / **V-S1**: only in one bracketing sheet. Likely true for the X2600H when the feature is a FY18/FY19 era one, otherwise ASSUMED.
- **V-S5** / **V-S6**: seen only in client code or captures, not in an official sheet.
- **A**: ASSUMED, no source covers it for this model class.
- **N/A-X2**: official sheet marks it unavailable for the X2x00 column (and the X2600H is expected to match).

Every "V-both" row is an inference from the neighbouring generations, not a statement about the X2600H itself. If the X2600H sheet is ever found, re-check against it (see section 13).

## 2. Transport and protocol rules (telnet, TCP 23)

| Rule | Value | Source |
|---|---|---|
| Port | TCP 23, plain text, no login | S1, S2, S3 |
| Framing | `COMMAND(2 chars) + PARAMETER + CR (0x0D)`; parameter up to 25 chars; ASCII 0x20 to 0x7F | S1, S2, S3 |
| Query | append `?` (some commands use `CMD ?` with a space, see tables); reply format equals the event format | S1, S2 |
| Command spacing | send commands at 50 ms or more intervals | S1, S2, S3 |
| Response time | response to a `?` query is due within 200 ms | S1, S2, S3 |
| Event time | unsolicited event is sent within 5 s after the state changed | S1, S2, S3 |
| After power on | wait 1 s after `PWON` before the next command | S1, S2, S3 |
| Max message length | 135 bytes | S1, S2, S3 |
| Network setting | "Network Control" (older docs: "Network Standby Mode") must be "Always On", otherwise the receiver ignores network commands in standby (so `PWON` from standby fails) | S1, S2 |
| Connections | One active telnet connection; a second client is refused or the first starves | S7 (HA), S5 README ("Receivers support only one active telnet connection"); the refusal behaviour is from ioBroker/openHAB community notes, not an official document. V (behaviour exact text A) |
| Keep alive | none documented by Denon. denonavr sends `PW?` after 30 s of silence and reconnects after 60 s | S5 `api.py` |
| Concurrency | commands may be received while an event is being sent | S1 note A |
| Events | state changes made on the panel, the remote, the Denon app or HEOS app are pushed in the same format as the command; a query is answered for every command that has an event | S1 note G |
| Volume units | `MV00` to `MV98`; 80 = 0 dB; 3-digit parameter for half dB (`MV805` = +0.5 dB); 98 = +18 dB; 00 = minimum (shown as ---) | S1 note H/I, S2 "Volume_CMD" sheet |
| Channel level units | 38 to 62, 50 = 0 dB (-12 to +12 dB); half-dB steps use 3 chars (`505`) | S1, S2 |

Event behaviour caveats from the sheets (S1/S2 notes B to F):

- Changing input also changes channel volumes and surround mode, so `CV*` and `MS` events follow an `SI` change. If the values are unchanged, no event is sent.
- Setting the same surround mode again produces an `MS` event but no `CV` events.
- Before the new surround mode is reported, the previous one is reported first (two `MS` events per change).
- `CV?` returns one `CVxx nn` line per speaker that exists in the speaker configuration, terminated by `CVEND`.
- `SD?` can return `SDARC` or `SDEARC` (event only in S2) and `SDNO`.

Responses seen by clients that are not in the sheets (S5): `MVMAX nn` (max volume limit, not reliably pushed when the limit is changed), `SSVCTZMALIM` (zone max volume limit event), `SS...` events for settings pages.

## 3. HTTP interfaces

Facts from S5/S6/S9/S10. No request was made. Ports for X2600H are ASSUMED to follow the "AVR-X 2016" type of denonavr (HTTP control on 8080, UPnP description on 60006); S10 reports the web interface of some models on 80, 8080 or 10080 and old pages returning 403. Port 10443 is not mentioned in any source read (not verified).

| Endpoint | Method | Purpose | Source |
|---|---|---|---|
| `/goform/formiPhoneAppDirect.xml?<telnet command>` | GET | Send any telnet command string (spaces as `%20`). Status queries through it return 200 with empty body, so use it for control only | S5, S10; V |
| `/goform/formiPhoneAppPower.xml?1+PowerOn` / `PowerStandby` | GET | Power | S5; V |
| `/goform/formiPhoneAppVolume.xml?1+<dB>` | GET | Set volume (value is relative dB with one decimal, e.g. `-30.0`) | S5; V |
| `/goform/formiPhoneAppMute.xml?1+MuteOn` / `MuteOff` | GET | Mute | S5; V |
| `/goform/formMainZone_MainZoneXml.xml` (`?ZoneName=ZONE2`) | GET | Main/zone state XML (older interface); `formMainZone_MainZoneXmlStatus.xml`, `formZone2_Zone2XmlStatus.xml`, `formZone3_Zone3XmlStatus.xml` give shorter status | S5; V |
| `/goform/Deviceinfo.xml` | GET | Model name, `CommApiVers` (0210/0220/0250/0300/0301), `DeviceZones` | S5; V (case-sensitive URL, S10) |
| `/goform/formNetAudio_StatusXml.xml`, `formTuner_TunerXml.xml`, `formTuner_HdXml.xml` | GET | Net audio, tuner status | S5; V |
| `/goform/AppCommand.xml` | POST XML | `<cmd id="1">` commands (below) | S5, S6, S9; V |
| `/goform/AppCommand0300.xml` | POST XML | `<cmd id="3">` commands (below) | S5, S6; V |
| `/NetAudio/index.put.asp` | POST | Net audio control (legacy) | S5; V |
| `/upnp/desc/aios_device/aios_device.xml` (port 60006) | GET | UPnP device description | S5; V |

AppCommand request format (S5 `api.py`): body is `<tx><cmd id="N">Name</cmd>...</tx>`; at most 5 `<cmd>` elements per `<tx>` root (more gives an error), but several `<tx>` roots may be concatenated in one body; the reply is `<rx>` with one `<cmd>` or `<error>` child per request, in order. Set commands reply `<rx>OK</rx>`. No custom headers needed.

### AppCommand.xml (`cmd id="1"`)

| Command | Parameters | Query/Set | Source / label |
|---|---|---|---|
| `GetFriendlyName` | none | query | V-S5 |
| `GetAllZonePowerStatus` | none; reply zone1/zone2(/zone3) ON/OFF | query | V-S5, S6, S9 |
| `GetAllZoneMuteStatus` | none | query | V-S5, S6 |
| `GetAllZoneSource` | none; reply `<source>` per zone | query | V-S5, S6 |
| `GetAllZoneVolume` | none; reply `volume`, `state`, `limit` (max volume), `disptype`, `dispvalue` | query | V-S5, S6, S9 |
| `GetAllZoneStereo` | none; `status`, `zones`, `selections` | query | V-S6, S9 |
| `GetZoneName` | none | query | V-S6 |
| `GetECO` | none; `<mode>` | query | V-S5, S6 |
| `GetAutoStandby` | none | query | V-S5 |
| `GetDimmer` | none; `<value>` | query | V-S5 |
| `GetSurroundModeStatus` | none; `<surround>` | query | V-S5 |
| `GetToneControl` | none; `status`, `adjust`, `basslevel`, `bassvalue`, `treblelevel`, `treblevalue` | query | V-S5 |
| `GetRenameSource`, `GetDeletedSource` | none | query | V-S5 (reply layout not read) |
| `GetQuickSelectName` | `<zone>Main</zone>` | query | V-S6 |
| `SetPower` | `<zone>` Main/Zone2, `<value>` ON/STANDBY | set | V-S9 |
| `SetAllZonePower` | `<value>` ON/STANDBY | set | V-S9 |
| `SetInputFunction` | `<zone>`, `<value>` (e.g. TV, SOURCE) | set (discrete) | V-S6, S9 |
| `SetQuickSelect` | `<zone>Main</zone>`, `<value>` 1 to 4 (S6 saw 1-4) | set | V-S6 |
| `SetAllZoneStereo` | `status` 1/0, `zones` bitmask (`100` on, `000` off) | set | V-S9 |
| `SetChLevel` | `<name>` channel (FL, FR, C, SL, SR, SW...), `<value>` 0 to 48 (24 = 0 dB, -12 dB to +12 dB) | set (discrete) | V-S6 |
| `SetDialogLevel` | `<value>` 0 to 48 (24 = 0 dB per capture note) | set | V-S6 |
| `SetToneControl` | set element (placeholder only in S5) | set | V-S5 (parameters ASSUMED) |

### AppCommand0300.xml (`cmd id="3"`, `<name>` + `<list><param name=...>`)

| Command | Parameter names | Values | Source / label |
|---|---|---|---|
| `GetAudyssey` | `dynamiceq`, `reflevoffset`, `dynamicvol`, `multeq` (reply attributes `control`) | read | V-S5 |
| `GetAudysseyInfo` | `eqname`, `eqvalue`, `dynamiceq`, `dynamicvol` | read | V-S6 |
| `SetAudyssey` | `dynamiceq` | 0/1 | V-S5, S6 |
| `SetAudyssey` | `reflevoffset` | 0 to 3 (0, 5, 10, 15 dB) | V-S5, S6 |
| `SetAudyssey` | `multeq` | numeric index (denonavr maps Off/Flat/L-R Bypass/Reference/Manual; exact index table in S5 `const.py`) | V-S5, S6 |
| `SetAudyssey` | `dynamicvol` | 0 off, 1 light, 2 medium, 3 heavy | V-S5, S6 |
| `SetSurroundParameter` | `loudness` | 0/1 | V-S6 |
| `SetSurroundParameter` | `dyncomp` (DRC / Dolby DCO) | 0 off, 1 low, 2 med, 3 high | V-S6 |
| `SetSurroundParameter` | `lfe` | 0 to -10 | V-S6 |
| `SetSurroundParameter` | `cspread` (center spread) | 0/1 | V-S6 |
| `GetSoundMode` | `movie`, `music`, `game`, `pure` | read | V-S6 |
| `SetSoundMode` | `genre` | numeric genre: 1 = movie (S6), 4 = pure direct group (S6); music and game values ASSUMED | V-S6 |
| `GetSoundModeList` | `genrelist` | reply lists `listno`, `dispname`, `selected` for the current genre | V-S6 |
| `SetSoundModeList` | `listno` | index in the list returned for the current genre | V-S6 |
| `GetAudioInfo` | `inputmode`, `output`, `signal`, `sound`, `fs` | read | V-S6 |
| `GetInputSignal` | `inputsigall` | read | V-S6 |
| `GetActiveSpeaker` | `activespall` | read | V-S6 |
| `GetVideoInfo` | `videooutput`, `hdmisigin`, `hdmisigout` | read | V-S6 |
| `GetSourceRename` / `SetSourceRename` | list; `SetSourceRename` param name = input code (e.g. `DVD`), text = new name | read/set | V-S6 |
| `SetFirmware` | `timezone` | set (not a control function) | V-S6 |

Captures S6 are from a FY18/FY19 era X1500H, so the AppCommand set is expected on the X2600H (same app generation): **ASSUMED** but high likelihood. `GetChLevel`, `GetSubwooferLevel`, `GetRestorer`, `SetPowerSaving`, and a GetDimmer set counterpart were named in the brief but appear in none of the sources read: not verified; dimmer/ECO/auto standby are set by telnet (`DIM`, `ECO`, `STBY`).

## 4. Power and zones

| Function | Command(s) | Parameters / range | Query | Event | Type | Label |
|---|---|---|---|---|---|---|
| Whole-unit power | `PWON`, `PWSTANDBY` | ON, STANDBY | `PW?` | yes | discrete | V-both |
| Main zone | `ZMON`, `ZMOFF` | ON, OFF | `ZM?` | yes | discrete | V-both |
| Zone 2 power | `Z2ON`, `Z2OFF` | ON, OFF; needs "Amp Assign = Zone 2" on the X2x00 class (note @10) | `Z2?` | yes | discrete | V-both |
| Zone 2 source follow | `Z2SOURCE` | zone 2 uses main source | `Z2?` | yes | discrete | V-both |
| Zone 3 | `Z3ON`/`Z3OFF` etc. | not on X2x00 class (S1/S2 mark X6/X4 only) | `Z3?` | yes | discrete | N/A-X2 |
| Sleep timer main | `SLPOFF`, `SLP001`..`SLP120` | minutes, 3 digits, step 10 on UI | `SLP?` | yes | discrete | V-both |
| Sleep timer Z2 | `Z2SLPOFF`, `Z2SLP001`..`Z2SLP120` | same | `Z2SLP?` | yes | discrete | V-both |
| Auto standby main | `STBY15M`, `STBY30M`, `STBY60M`, `STBYOFF` | S1/S2 list 15M/30M/60M/OFF; denonavr also maps 2H/4H/8H (newer models) | `STBY?` | yes | discrete | V-both |
| Auto standby Z2 | `Z2STBY2H`, `Z2STBY4H`, `Z2STBY8H`, `Z2STBYOFF` | | `Z2STBY?` | yes | discrete | V-both |
| ECO mode | `ECOON`, `ECOAUTO`, `ECOOFF` | | `ECO?` | yes | discrete | V-both |
| Dimmer (display) | `DIM BRI`, `DIM DIM`, `DIM DAR`, `DIM OFF`, `DIM SEL` (toggle through Bright, Dim, Dark, Off) | | `DIM ?` | yes | discrete + toggle | V-both |
| Remote lock / panel lock | `SYREMOTE LOCK ON/OFF`, `SYPANEL LOCK ON/OFF`, `SYPANEL+V LOCK ON` | | none | no | discrete | V-both |
| Triggers | `TR1 ON/OFF`, `TR2 ON/OFF` | S1/S2: X3/X4/X6 only | `TR?` | yes | discrete | N/A-X2 |
| System reset | `SYRST` | factory reset: do not expose | none | no | command | V-S2 |
| Network restart | `NSRBT` | | none | no | command | V-S2 |
| Upgrade ID | `UGIDN` | returns 12-digit ID | `UGIDN` | yes | query | V-both |
| Remote maintenance | `RM STA`, `RM END`, `RM ?` | | `RM ?` | yes | | V-S3 only |
| All zone stereo | `MNZST ON`, `MNZST OFF` | | `MNZST?` | yes | discrete | V-both |

## 5. Master volume, mute, balance

| Function | Command(s) | Parameters / range | Query | Event | Type | Label |
|---|---|---|---|---|---|---|
| Master volume absolute | `MV00`..`MV98`, half steps `MV455` style (3 chars) | 80 = 0 dB (relative scale -80 to +18) | `MV?` | yes | discrete | V-both |
| Master volume step | `MVUP`, `MVDOWN` | 0.5 dB steps (UI-dependent) | | yes | up/down | V-both |
| Max volume limit | no telnet set command in S1/S2/S3 | `MVMAX nn` is received as info (S5); HTTP `GetAllZoneVolume` returns `<limit>`; telnet `SSVCTZMALIM...` event (S5 comment) | `MV?` (MVMAX may follow) | partly | read-only here | V-S5 (not in sheets) |
| Mute main | `MUON`, `MUOFF` | | `MU?` | yes | discrete | V-both |
| Zone 2 volume | `Z2<nn>`, `Z2UP`, `Z2DOWN` | `Z280` = 0 dB, same scale | `Z2?` returns power, source, volume, mute together | yes | discrete + up/down | V-both |
| Zone 2 mute | `Z2MUON`, `Z2MUOFF` | | `Z2MU?` | yes | discrete | V-both |
| Balance | `BLR12`, `BLL01`..`BLL12`, `BLLEFT`, `BLRIGHT` (L12..L01, 0, R1..R12) | S2: not on any listed model | `BL?` | | | N/A-X2 |
| Zone 2 stereo/mono | `Z2CSST`, `Z2CSMONO` | S1/S2: not X2x00 | `Z2CS?` | yes | | N/A-X2 |
| Zone 2 channel level | `Z2CVFL nn`, `Z2CVFR nn`, `UP/DOWN` | 38 to 62 | `Z2CV?` | yes | discrete | V-both |
| Zone 2 tone | `Z2PSBAS nn`, `Z2PSTRE nn`, `UP/DOWN` | 40 to 60 (-10 to +10); `Z2PSBAS ?` | | yes | discrete | N/A-X2 (X3/X4/X6 only) |
| Zone 2 HPF | `Z2HPFON/OFF`, `Z2HDA THR/PCM` | | `Z2HPF?`, `Z2HDA?` | yes | | N/A-X2 |

## 6. Input source and video select

| Function | Command(s) | Values | Query | Event | Type | Label |
|---|---|---|---|---|---|---|
| Main input | `SI<name>` | `PHONO`, `CD`, `DVD`, `BD`, `TV`, `SAT/CBL`, `MPLAY`, `GAME`, `TUNER`, `HDRADIO` (NA only), `AUX1`, `AUX2`, `AUX3`..`AUX7` (when "Additional Source" is on), `NET`, `BT`, plus in S2 `8K` | `SI?` | yes | discrete | V-both (8K V-S2 only; not on a 4K model: N/A) |
| NET-based inputs | `SIUSB/IPOD`, `SIUSB`, `SIIPD`, `SIIRADIO`, `SISERVER`, `SIFAVORITES`, `SIIRP`, `SIFVP`, `SISPOTIFY`, `SIPANDORA`, `SISIRIUSXM`, `SIFLICKR` | in the 2014/2015 sheets (S3); S1/S2 reduce NET-family to `NET` (HEOS) and `BT`; HEOS CLI selects services | | yes | discrete | V-S3, N/A-S1/S2 |
| Zone 2 input | `Z2<name>` | same names as `SI` plus `SOURCE`; also `Z2QUICK1`..`Z2QUICK5` | `Z2?` | yes | discrete | V-both |
| Video select | `SV<name>`, `SVON`, `SVOFF`, `SVSOURCE` | `DVD`, `BD`, `TV`, `SAT/CBL`, `MPLAY`, `GAME`, `AUX1`..`AUX7`, `CD`, (`8K` S2) | `SV?` | yes | discrete | V-both |
| Digital input mode | `SDAUTO`, `SDHDMI`, `SDDIGITAL`, `SDANALOG`, `SD7.1IN`, `SDNO` | | `SD?` (also returns `SDARC`, `SDEARC` as event only) | yes | discrete | V-both; `SDEARC` V-S2 |
| Digital decode | `DCAUTO`, `DCPCM`, `DCDTS` | | `DC?` | yes | discrete | V-S3 (not in S1/S2 main sheets) |
| Source rename / input assignment | no telnet command in S1/S2/S3 (the brief's `SSFUN` is not in any official sheet read). AppCommand0300 `GetSourceRename`/`SetSourceRename` (S6) | | | | | `SSFUN` A; rename V-S6 |
| Source switch with HEOS | HEOS CLI `browse/play_input?pid=..&input=inputs/...` | see section 11 | | | | V-S4 |

## 7. Surround and sound modes (`MS`)

Selecting: `MS<mode>`; query `MS?`; event yes. All discrete. Parameter is the mode name text. S2 (X2700H) list below; S1 (X2400H) is the same minus the 2018+ names (`MSDOLBY AUDIO-*`, `MSVIRTUAL:X`, `*VIRTUAL:X` combos, `MSIMAX*`). Per-model flags for the X2x00 column show Dolby and DTS families as available and Auro and IMAX as not available.

| Group | Commands (command strings) | Label |
|---|---|---|
| Quick genre | `MSMOVIE`, `MSMUSIC`, `MSGAME` | V-both |
| Direct | `MSDIRECT` (reports `MSDIRECT` or `MSDSD DIRECT`), `MSPURE DIRECT` (reports `MSPURE DIRECT` or `MSDSD PURE DIRECT`) | V-both |
| Stereo family | `MSSTEREO`, `MSAUTO`, `MSMCH STEREO`, `MSROCK ARENA`, `MSJAZZ CLUB`, `MSMONO MOVIE`, `MSMATRIX`, `MSVIDEO GAME`, `MSVIRTUAL`; `MSWIDE SCREEN`, `MSSUPER STADIUM`, `MSCLASSIC CONCERT` are `---` for all models in S2 | V-both (last three N/A) |
| Previous/next | `MSLEFT`, `MSRIGHT` (move to previous/next mode; reply is the resulting `MS` event) | V-both |
| Dolby | `MSDOLBY DIGITAL`, `MSDOLBY PRO LOGIC`, `MSDOLBY PLII MV/MS/GM` (S2), `MSDOLBY PL2X C/M/G`, `MSDOLBY PL2Z H`, `MSDOLBY ATMOS`, `MSDOLBY AUDIO-DSUR`, `MSDOLBY AUDIO-DD`, `MSDOLBY D EX`, `MSDOLBY D+PL2X C/M`, `MSDOLBY D+PL2Z H`, `MSDOLBY AUDIO-DD+DSUR`, `MSDOLBY D+NEO:X C/M/G`, `MSDOLBY AUDIO-DD+NEURAL:X`, `MSDOLBY AUDIO-DD+`, `MSDOLBY D+ +EX`, `MSDOLBY D+ +PL2X C/M`, `MSDOLBY D+ +PL2Z H`, `MSDOLBY AUDIO-DD+ +DSUR`, `MSDOLBY D+ +NEO:X C/M/G`, `MSDOLBY AUDIO-DD+ +NERUAL:X` (sic, typo in sheet), `MSDOLBY AUDIO-TRUEHD`, `MSDOLBY HD+EX`, `MSDOLBY HD+PL2X C/M`, `MSDOLBY HD+PL2Z H`, `MSDOLBY AUDIO-TRUEHD+DSUR`, `MSDOLBY HD+NEO:X C/M/G`, `MSDOLBY AUDIO-TRUEHD+NEURAL:X` | V-both for the classic names; `MSDOLBY AUDIO-*` and `NEURAL:X` names V-S2 (S1 uses `MSDOLBY SURROUND`, `MSDOLBY D+DS` style: V-S1) |
| DTS | `MSDTS SURROUND`, `MSDTS NEO:6 C/M`, `MSDTS NEO:X C/M/G`, `MSNEURAL:X`, `MSVIRTUAL:X`, `MSDTS ES DSCRT6.1`, `MSDTS ES MTRX6.1`, `MSDTS+PL2X C/M`, `MSDTS+PL2Z H`, `MSDTS+DSUR`, `MSDTS96/24`, `MSDTS96 ES MTRX`, `MSDTS+NEO:6`, `MSDTS+NEO:X C/M/G`, `MSDTS+NEURAL:X`, `MSDTS+VIRTUAL:X`, `MSDTS ES MTRX+NEURAL:X`, `MSDTS ES DSCRT+NEURAL:X`, `MSDTS ES 8CH DSCRT`, `MSDTS EXPRESS`, `MSDTS HD`, `MSDTS HD MSTR`, `MSDTS HD+PL2X C/M`, `MSDTS HD+PL2Z H`, `MSDTS HD+DSUR`, `MSDTS HD+NEO:6`, `MSDTS HD+NEO:X C/M/G`, `MSDTS HD+NEURAL:X`, `MSDTS HD+VIRTUAL:X`, `MSDTS:X`, `MSDTS:X MSTR`, `MSDTS:X+VIRTUAL:X` | classic V-both; `VIRTUAL:X` and `MSDTS:X*` V-S2 (DTS:X itself shipped 2017, listed for X2400H in S1 as `MSDTS:X`: V-both) |
| IMAX | `MSIMAX DTS`, `MSIMAX DTS+NEURAL:X`, `MSIMAX DTS+VIRTUAL:X`, `MSIMAX DTS:X`, `MSIMAX DTS:X+VIRTUAL:X` | S2: X6/X4/X3 only: N/A-X2 |
| Multi-channel in | `MSMULTI CH IN`, `MSMULTI CH IN 7.1`, `MSM CH IN+DOLBY EX`, `MSM CH IN+PL2X C/M`, `MSM CH IN+PL2Z H`, `MSM CH IN+DSUR`, `MSM CH IN+NEO:X C/M/G`, `MSM CH IN+NEURAL:X`, `MSM CH IN+VIRTUAL:X`; event only `MS7.1IN` | V-both (the 7.1 in path needs a model with 7.1 analog input: the X2600H has none, so these only appear if the source is multichannel PCM: A) |
| Auro-3D | `MSAURO3D`, `MSAURO2DSURR`, `PSAUROPR SMA/MED/LAR/SPE/MOV`, `PSAUROST nn`, `PSAUROMODE DRCT/EXP` | S1/S2: X6/X4 only (upgrade): N/A-X2 |
| Japan-only AAC | `MSMPEG2 AAC`, `MSAAC+...` | Japan models only: N/A |
| During all zone stereo | event `MSALL ZONE STEREO` | V-S2 |
| Status | `MS?` | V-both |
| Quick select (user presets 1 to 5) | `MSQUICK1`..`MSQUICK5`; store current state: `MSQUICK1 MEMORY`..`MSQUICK5 MEMORY`; query `MSQUICK ?` (reply `MSQUICKn` or `MSQUICK0` when none); Z2: `Z2QUICK1`..`Z2QUICK5`, `Z2QUICKn MEMORY`, `Z2QUICK ?` | V-both; discrete |
| Smart select | `MSSMART1..` is Marantz only (S5); Denon models use Quick Select | N/A (Denon) |
| Surround parameters | see section 8 | |

Quick select on the receiver also recalls input, volume and sound settings per the user's stored preset; the receiver reports the resulting `SI`, `MS`, `MV`... events afterwards (S1 notes B to F). Whether `QUICK` includes the volume is a UI setting and not documented in the sheets.

## 8. Audio settings (`PS` family, `CV`)

"Type" column: D = discrete absolute value, T = toggle (state flips; ON and OFF given explicitly means discrete), U = up/down only.

| Function | Commands | Range | Query | Event | Type | Label |
|---|---|---|---|---|---|---|
| Channel level | `CV<ch> nn`, `CV<ch> UP/DOWN`, ch = `FL FR C SW SL SR SBL SBR SB FHL FHR FWL FWR TFL TFR TML TMR TRL TRR RHL RHR FDL FDR SDL SDR BDL BDR SHL SHR TS CH` | 38 to 62 (50 = 0 dB; -12 to +12 dB), 3 chars for half dB (`505`); SW also `00` = off; S2 also `CVSW ON/OFF`: N/A | `CV?` (list, ends `CVEND`); only speakers present reply | yes | D + U/D | V-both for FL FR C SW SL SR SBL SBR SB FHL FHR TFL TFR TML TMR FDL FDR; others by speaker config |
| Reset channel levels | `CVZRL` | | | replies full list | command | V-both |
| Channel level menu | `MNCHL` | on screen toggle | | | toggle | V-both |
| Subwoofer on/off | `PSSWR ON/OFF` | | `PSSWR ?` | yes | D | V-both |
| Subwoofer level | `PSSWL nn`, `PSSWL UP/DOWN`, `PSSWL ON/OFF`; second sub `PSSWL2` | 38 to 62 (50 = 0 dB), `00` off; `PSSWL2`: X3/X4/X6 only | `PSSWL ?` (returns ON/level) | yes | D + U/D | V-both; SWL2 N/A-X2 |
| Center level | `PSCLV nn`, `UP/DOWN` | 38 to 62 | `PSCLV ?` | yes | D + U/D | V-S2 (mid models available; A for X2600H) |
| LFE level | `PSLFE nn`, `UP/DOWN` | 00 to 10 (0 to -10 dB) | `PSLFE ?` | yes | D + U/D | V-both |
| LFE for 7.1 in | `PSLFL 00/05/10/15` | N/A on all in S1/S2 | | | | N/A |
| Tone control on/off | `PSTONE CTRL ON/OFF` | | `PSTONE CTRL ?` | yes | D | V-both |
| Bass | `PSBAS nn`, `UP/DOWN` | 44 to 56 usable (-6 to +6 dB), 50 = 0 | `PSBAS ?` | yes | D + U/D | V-both |
| Treble | `PSTRE nn`, `UP/DOWN` | same | `PSTRE ?` | yes | D + U/D | V-both |
| Audyssey MultEQ mode | `PSMULTEQ:AUDYSSEY`, `:BYP.LR`, `:FLAT`, `:OFF` (AUDYSSEY = Reference, BYP.LR = L/R Bypass) | | `PSMULTEQ: ?` | yes | D | V-both (`:MANUAL` only S3) |
| Dynamic EQ | `PSDYNEQ ON/OFF` | | `PSDYNEQ ?` | yes | D | V-both |
| Reference level offset | `PSREFLEV 0/5/10/15` | dB | `PSREFLEV ?` | yes | D | V-both |
| Dynamic Volume | `PSDYNVOL OFF/LIT/MED/HEV` | | `PSDYNVOL ?` | yes | D | V-both |
| Audyssey LFC | `PSLFC ON/OFF` | S1/S2: X3 and above only | `PSLFC ?` | yes | D | N/A-X2 |
| Containment amount | `PSCNTAMT nn`, `UP/DOWN` | 01 to 07 | `PSCNTAMT ?` | yes | D + U/D | N/A-X2 (X3 and above) |
| Dialogue level ("Dialog Control") | `PSDIC nn`, `UP/DOWN` | 00 to 06 (S2); 03 default | `PSDIC ?` | yes | D + U/D | V-both |
| Dialogue level, app style | AppCommand `SetDialogLevel` value 0 to 48 (24 = 0 dB) | | | | D | V-S6 (X1500H) |
| Dialogue enhancer | `PSDEH OFF/LOW/MED/HIGH` | S1/S2: X6 only | `PSDEH ?` | yes | D | N/A-X2 |
| Loudness management | `PSLOM ON/OFF` | | `PSLOM ?` | yes | D | V-both |
| Cinema EQ | `PSCINEMA EQ.ON/OFF` | | `PSCINEMA EQ. ?` | yes | D | V-both |
| Dynamic range compression | `PSDRC AUTO/LOW/MID/HI/OFF` | | `PSDRC ?` | yes | D | V-both |
| Audio restorer | `PSRSTR OFF/LOW/MED/HI` | LOW = mode 3, MED = mode 2, HI = mode 1 | `PSRSTR ?` | yes | D | V-both |
| M-DAX | `PSMDAX ...` | Marantz only (S5); Denon uses Audio Restorer | | | | N/A (Denon) |
| Graphic EQ | `PSGEQ ON/OFF` | | `PSGEQ ?` | yes | D | V-both |
| Headphone EQ | `PSHEQ ON/OFF` | | `PSHEQ ?` | yes | D | V-both |
| Audio delay (lip sync) | `PSDELAY nnn`, `UP/DOWN` | 000 to 500 ms (S2 notes up to 500 since FY16); S1: 0 to 200 | `PSDELAY ?` | yes | D + U/D | V-both |
| Delay time (surround delay) | `PSDEL nnn`, `UP/DOWN` | 000 to 300 ms (3 ms steps to 60 ms, then 10 ms) | `PSDEL ?` | yes | D + U/D | V-both |
| Auto lip sync | `SSHOSALS` | Marantz only (S5 raises an error on Denon) | | | | N/A (Denon) |
| Bass sync | `PSBSC nn`, `UP/DOWN` | 00 to 16 | `PSBSC ?` | yes | D + U/D | N/A-X2 (X4/X6 only) |
| Room size | `PSRSZ S/MS/M/ML/L` | | `PSRSZ ?` | yes | D | V-both |
| Center spread | `PSCES ON/OFF` | S1: all; S2: no model | `PSCES ?` | yes | D | V-S1 only |
| Center width, image, dimension, panorama, effect | `PSCEN`, `PSCEI`, `PSDIM`, `PSPAN`, `PSEFF` | S1/S2 mark all as `---` for the X2x00 column | | | | N/A |
| Neural:X | `PSNEURAL ON/OFF` | | `PSNEURAL ?` | yes | D | V-both |
| Speaker virtualizer | `PSSPV ON/OFF` | | `PSSPV ?` | yes | D | V-S2 (A for X2600H) |
| Effect speaker selection | `PSSP:FL`, `PSSP:HF` (S2); more combos in S3 | S2: X6/X4/X3 | `PSSP: ?` | yes | D | N/A-X2 |
| Front speaker A/B | `PSFRONT SPA/SPB/A+B` | requires "Amp assign = Front B" (note @9) | `PSFRONT?` | yes | D | conditional |
| Speaker preset | `SPPR 1`, `SPPR 2` | | `SPPR ?` | yes | D | V-S2 (A for X2600H) |
| Bluetooth transmitter | `BTTX ON/OFF/SP/BT` (SP = Bluetooth + speakers, BT = Bluetooth only) | | `BTTX ?` | yes | D | V-S2 (A for X2600H) |
| IMAX settings | `PSIMAX AUTO/ON/OFF`, `PSIMAXAUD AUTO/MANUAL`, `PSIMAXHPF`, `PSIMAXLPF`, `PSIMAXSWM ON/OFF` | X6/X4/X3 only | `... ?` | | D | N/A-X2 |
| Dirac, Tactile transducer (`SSTTR*`), room EQ names | `PSDIRAC`, `SSTTR`, `SSTTRLEV`, `SSTTRLPF` | in S5 only (Denon FY21+ and IMAX models); not in S1/S2 | | | | A (not for X2600H) |
| Auro-3D | see section 7 | | | | | N/A-X2 |
| Picture (video processing) | `PVOFF/STD/MOV/VVD/STM/CTM/DAY/NGT`, `PVCN`, `PVBR`, `PVST`, `PVDNR`, `PVENH` | `PVCN/BR/ST` 000 to 100 (50 = 0); `PVENH` 00 to 12 | `PV?`, `PVCN ?`... | yes | D + U/D | V-both for X2x00 column |
| Zone 2 EQ | see section 5 | | | | | |

## 9. Video, HDMI and system-level settings

| Function | Commands | Values | Query | Event | Type | Label |
|---|---|---|---|---|---|---|
| HDMI monitor out | `VSMONIAUTO`, `VSMONI1`, `VSMONI2` | Auto, HDMI 1, HDMI 2 | `VSMONI ?` | yes | D | V-both |
| HDMI audio out | `VSAUDIO AMP`, `VSAUDIO TV` | amp or TV | `VSAUDIO ?` | yes | D | V-both |
| Video processing mode | `VSVPMAUTO`, `VSVPMGAME`, `VSVPMMOVI`, `VSVPMBYP` | Auto, Game, Movie, Bypass | `VSVPM ?` | yes | D | V-both (BYP V-both for X2x00 column) |
| Resolution (scaler) | `VSSC48P`, `VSSC10I`, `VSSC72P`, `VSSC10P`, `VSSC10P24`, `VSSC4K`, `VSSC4KF`, `VSSCAUTO`; HDMI-specific `VSSCH...`; S2: `VSSC8K`, `VSSCH8K` | | `VSSC ?`, `VSSCH ?` | yes | D | V-S1 for 4K models; `4KF` and 8K N/A for X2x00 |
| Aspect | `VSASPNRM`, `VSASPFUL` | 4:3, 16:9 | `VSASP ?` | yes | D | V-both |
| Vertical stretch | `VSVST ON/OFF` | `---` all | | | | N/A |
| ARC / eARC | event only: `SDARC`, `SDEARC` as replies to `SD?`; no documented command to enable or disable ARC/eARC or HDMI CEC in the sheets | | `SD?` | yes | read-only | V-S2 (event); control A |
| HDMI CEC on/off | via RC extension code: `RCKSK0410826` (on), `RCKSK0410827` (off), per denonavr | | | | D | V-S5 (not in the sheets) |
| Dolby Atmos toggle, input-mode, page keys | `RCKSK0410348` (Atmos toggle), `RCKSK0410352/58/57/59/53` (input mode select/auto/HDMI/digital/analog), `RCKSK0410945/46` (page up/down) | codes from S5, undocumented in the sheets | | | toggle | V-S5 |
| Extension / RC commands | `RC<fmt><data>`: `RCKSK` (Kaseikyo), `RCSHP` (Sharp) + 7-digit code; e.g. `RCKSK0410002` = all power on. The IR code list is a separate Denon document that was not found | | | | command | V-both (format); codes V-S5 |
| Status request (denonavr) | `RCSHP0230030` | triggers a full refresh in the app | | | | V-S5 |

## 10. Tuner, navigation and menu

| Function | Commands | Values | Query | Event | Type | Label |
|---|---|---|---|---|---|---|
| Tuner frequency | `TFANUP`, `TFANDOWN`, `TFAN<6 digits>` | 6 digits: `TFAN105000` = FM 105.00 MHz; values below 050000 are AM (sheet: >050000 is FM) | `TFAN?` | yes | D + U/D | V-both (available on the X2700H column, North American exclusions apply to the X3/X4 columns only: the X2600H has a tuner) |
| Tuner preset | `TPAN01`..`TPAN56`, `TPANUP`, `TPANDOWN`, `TPANMEM`, `TPANMEM<nn>`; `TPANOFF` (event) | | `TPAN?` | yes | D + U/D | V-both |
| Tuner band/mode | `TMANAM`, `TMANFM`, `TMANDAB` (DAB model only), `TMANAUTO`, `TMANMANUAL` | | `TMAN?` | yes | D | V-both |
| RDS name | query `TFANNAME?` | Europe and Asia-Pacific models only | | | read | V-S2 |
| DAB commands (`DA...`) | `DADRC ONE/HLF/OFF`, `DAODR ALP/MLT`, `DA ?` | DAB model only | | | | N/A for US X2600H |
| HD Radio | `TFHD`, `TPHD`, `TMHD`, `HD?` | N/A in S2 (NA model flag); present in S3 for old models | | | | N/A |
| On-screen menu cursor | `MNCUP`, `MNCDN`, `MNCLT`, `MNCRT`, `MNENT`, `MNRTN` | | none | no | keypress (command only) | V-both |
| Option / info | `MNOPT`, `MNINF` | | none | no | keypress | V-both |
| Setup menu | `MNMEN ON`, `MNMEN OFF` | | `MNMEN?` | yes | D | V-both |
| Instant Prevue | `MNPRV ON/OFF` | | `MNPRV?` | | | V-S3 only (not in S1/S2) |
| Net/USB transport | `NS9A` play, `NS9B` pause, `NS9C` stop, `NS9D` skip +, `NS9E` skip -, `NS90`-`NS94` cursor/enter, `NS9F`/`NS9G` search, `NS9H/I/J` repeat, `NS9K/M` random, `NSRPT`, `NSRND`, `NSB<nn>`/`NSC<nn>` preset call/memory, `NSFV MEM`, `NSA`/`NSE` OSD readback | S3 (FY14) has them. S1 and S2 do **not** list `NS*` except `NSRBT`, and their header says network operations on these models use the HEOS CLI. S5 still sends `NS9A/9B/9C` (Marantz and Denon) and `NSE`/`NSA` events exist (S5 `TELNET_EVENTS` include NS, NSA, NSE) | `NSE`/`NSA` | yes | keypress | V-S3; X2600H: A (S5 relies on them on newer models) |

## 11. HEOS CLI (TCP 1255) and network source

The AVR-X2600H is a HEOS built-in receiver (FY19). Source: S4 (v1.10, 2017) and the headers of S1/S2 ("network-related operation: use the CLI command").

| Topic | Fact | Label |
|---|---|---|
| Port and framing | TCP 1255; commands are `heos://group/command?attr=value&attr=value` terminated by `\r\n`; replies and events are JSON; `&`, `=`, `%` escaped as `%26`, `%3D`, `%25` | V-S4 (port 1255 is stated in S4 section 1, discovery via SSDP then telnet to 1255) |
| Connections | up to 32 simultaneous sockets per speaker (separate from telnet 23) | V-S4 |
| Events | disabled by default; `heos://system/register_for_change_events?enable=on` enables unsolicited events (`player_state_changed`, `player_now_playing_changed`, `player_now_playing_progress`, `player_volume_changed`, `players_changed`, `sources_changed`, `groups_changed`, `player_queue_changed`, `user_changed`...) | V-S4 |
| Heartbeat | `heos://system/heart_beat`; keep an idle connection open so the CLI module does not go dormant | V-S4 |
| Accounts | `system/check_account`, `sign_in`, `sign_out` (a HEOS account is required to browse services) | V-S4 |
| Players | `player/get_players`, `get_player_info`, `get_play_state`, `set_play_state` (play/pause/stop), `get_now_playing_media`, `get_volume`, `set_volume`, `volume_up/down`, `get_mute`, `set_mute`, `toggle_mute`, `get_play_mode`, `set_play_mode` (repeat, shuffle), queue commands, `play_next`, `play_previous`, `check_update` | V-S4 |
| Quick select | `player/set_quickselect`, `play_quickselect`, `get_quickselects` (LS/AVR devices only, v1.8) | V-S4 |
| Browse | `browse/get_music_sources`, `get_source_info`, `browse`, `search`, `play_stream`, `play_preset` (HEOS favorites), `play_input` (see below), `add_to_queue`, playlist commands, history | V-S4 |
| Input select via HEOS | `heos://browse/play_input?pid=<pid>&input=inputs/<name>` with names `aux1`..`aux7`, `hdmi_in_1`, `hdmi_arc_1`, `cable_sat`, `dvd`, `bluray`, `game`, `mediaplayer`, `cd`, `tuner`, `tvaudio`, `phono`, `aux_in_1`... | V-S4 |
| Group commands | `group/get_groups`, `set_group`, `set_volume`, volume up/down, mute; group control of an AVR as a source speaker is limited (note in S4) | V-S4 |
| Volume | HEOS `player/set_volume` (0 to 100 percent) is independent of the telnet `MV` scale | V-S4 |
| Telnet vs HEOS | the receiver's `SINET` selects the HEOS Music source; transport (play/pause/next) for HEOS content belongs to the CLI. S5 still sends `NS9A/B/C` over telnet for newer models, treat as ASSUMED to work | A |

## 12. Commands per interface

Only over HTTP AppCommand (no telnet equivalent found in S1/S2/S3):

- `GetAllZonePowerStatus`, `GetAllZoneMuteStatus`, `GetAllZoneSource`, `GetAllZoneVolume` (max volume `limit`, `state`, `dispvalue`), `GetAllZoneStereo`/`SetAllZoneStereo` with the zone bitmask: telnet only has `MNZST ON/OFF` and `MNZST?` (no bitmask).
- `GetSurroundModeStatus`, `GetSoundMode`/`SetSoundMode`, `GetSoundModeList`/`SetSoundModeList` (genre-based browsing of the modes with display names).
- `GetAudioInfo`, `GetInputSignal`, `GetActiveSpeaker`, `GetVideoInfo`, `GetAudysseyInfo` (signal and configuration read-outs): there is no telnet counterpart.
- `GetFriendlyName`, `GetZoneName`, `GetRenameSource`/`GetDeletedSource`/`GetSourceRename`/`SetSourceRename`, `GetQuickSelectName`.
- `SetPower`/`SetAllZonePower` per zone with a zone parameter, `SetAllZoneVolume`, `SetChLevel` (0 to 48 scale), `SetDialogLevel` (0 to 48 scale), `SetToneControl`.
- `Deviceinfo.xml` (model, API version, zones).

Only over telnet (no AppCommand equivalent found):

- Everything with an unsolicited event stream: all `PS*`, `CV*`, `MS`, `SI`, `MV`, `MU`, `ZM`, `PW`, `Z2*`, `SD`, `VS*`, `DIM`, `ECO`, `STBY`, `SLP`, `TR` events. HTTP has no event stream (polling only).
- `MNCUP/CDN/CLT/CRT/ENT/RTN/OPT/INF/CHL/MEN`, `MSQUICK1..5` and `MEMORY` stores, `PSMULTEQ:*`, `PSDYNEQ`, `PSREFLEV`, `PSDYNVOL` (also in AppCommand0300 as `SetAudyssey`), `PSLFE`, `PSBSC`, `PSDRC`, `PSRSTR`, `PSGEQ`, `PSHEQ`, `PSDEL`, `PSDELAY`, `PSRSZ`, tuner `TF/TP/TM`, `RC*` extension keys, `SY*` locks, `NSRBT`, `SYRST`, `UGIDN`.

Reachable over both: anything via `formiPhoneAppDirect.xml?<telnet string>` (control only, no replies), so a full telnet command set can be sent by HTTP GET; the state queries need telnet or AppCommand.

## 13. Gaps and caveats

1. The official X2600H sheet (`AVR-X2600H_X1600H_S950H_S750H_S650H_PROTOCOL_V01_20190729...xlsx`) was not retrievable (no Denon URL answers, the `assets.denon.com` guess returned 404, the Wayback Machine had no copy). The inventory above is a bracket (FY17 X2400H, FY21 X2700H). Features appearing in only one bracket sheet are ASSUMED for X2600H (marked in the tables).
2. The NS (network playback) telnet commands are in the FY14 sheet (S3) but were removed from the FY17 and FY21 sheets, which direct controllers to the HEOS CLI. Whether the X2600H answers `NS9A..` is unconfirmed.
3. AppCommand verification is from captures (X1500H) and client code; none from the X2600H.
4. Telnet limit: one concurrent connection, from HA and denonavr docs and community reports; second-connection behaviour (refused vs. kicks the first) is not stated in any Denon document.
5. `SSFUN`, `SSINFAISFSV` and other `SS*` settings-page commands named in the brief are in no official sheet read. Only `SSTTR*`, `SSHOSALS` and a zone volume limit event (`SSVCTZMALIM`) are mentioned in S5, and they target other models. Treat the whole `SS` family as unsupported for this project until probed.
6. `MVMAX` / max volume: no set command is documented anywhere; the limit can only be read (HTTP `limit`, `MVMAX` info).
7. Port 10443 and the exact HTTP port of the X2600H: not confirmed from any source (S10 reports ports 80, 8080 and 10080 on other models; denonavr uses 8080 for this generation).
8. ARC/eARC and HDMI CEC have no documented discrete telnet command; only `SDARC`/`SDEARC` as read events and the undocumented RC key codes of S5.
