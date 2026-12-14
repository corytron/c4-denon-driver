# Surround modes: what the AVR-X2600H can select, and what RealAVR offers (2026-12-13)

**Question.** The owner finds the driver's surround list very long, with many entries that cannot be selected on this receiver. Which modes can the X2600H really select, and what should the list hold?

**Sources.**
1. Denon's AVR-X2600H owner's manual, North American English edition: `https://manuals.denon.com/AVRX2600H/NA/EN/` (PDF `AVRX2600H_NA_EN.pdf`). Chapters used: "Selecting a sound mode" (pp. 114-124), "Sound modes and channel output" (p. 253), "Sound modes and surround parameters" (pp. 255-257), "Types of input signals, and corresponding sound modes" (pp. 258-260), and the Speaker Config notes (pp. 188-190). The PDF is saved under the gitignored `local/tmp/manual/` and is not committed; everything below is summarized in our own words.
2. Denon's public telnet protocol sheets (S1 X2400H, S2 X2700H), as summarized in `docs/research/denon-protocol-inventory.md` section 7 (`MS` commands).
3. The driver: `src/realavr_x2600h/dn/surround.lua` (the list), `dn/surface.lua` (Set Surround Mode, Next/Previous Surround Mode, the `SURROUND_MODE` variable), `dn/sound.lua` (`SET_SURROUND_MODE`, `SURROUND_MODE_CHANGED`), `driver.xml` (the `surround_modes` capability).
4. A read-only probe of the real receiver on 2026-12-13 (HTTP GET only; telnet untouched). Section 4.

## 1. The model's mode list (manual)

The manual names no Dolby Pro Logic, no Pro Logic II/IIx/IIz, no Neo:6, no Neo:X, no Dolby EX, no Auro-3D, no IMAX, no Wide Screen, Super Stadium or Classic Concert. Its upmixers are **Dolby Surround** and **DTS Neural:X**, plus **DTS Virtual:X** for layouts without height speakers.

The telnet `MS` text and the reported name come from the protocol sheets (inventory section 7). The sheets have two naming generations: S1 (older, `DOLBY SURROUND`, `DOLBY D+DS`) and S2 (`DOLBY AUDIO-DSUR`, `DOLBY AUDIO-DD+DSUR`). The X2600H is a 2019 model; which spelling its firmware reports is **not verified** (telnet was not touched).

### 1.1 Always selectable (any input): 17 families

| Manual name | `MS` command | Notes |
|---|---|---|
| Movie, Music, Game | `MSMOVIE`, `MSMUSIC`, `MSGAME` | Each button recalls the last mode used on it. The receiver then **reports the decoder it picks, not the button name**. |
| Direct | `MSDIRECT` | Reports `DIRECT`, or `DSD DIRECT` for DSD. |
| Pure Direct | `MSPURE DIRECT` | Display and analog video off. |
| Stereo | `MSSTEREO` | |
| Auto | `MSAUTO` | Reports the decoder it picks. |
| Multi Ch Stereo | `MSMCH STEREO` | The only mode besides Stereo that works in All Zone Stereo. |
| Mono Movie, Rock Arena, Jazz Club, Video Game, Matrix | `MSMONO MOVIE`, `MSROCK ARENA`, `MSJAZZ CLUB`, `MSVIDEO GAME`, `MSMATRIX` | "Original" modes. Each sits on one button only (Movie: Mono Movie; Music: Rock Arena, Jazz Club, Matrix; Game: Video Game), and the manual's tables show each only for 2-channel and multichannel PCM-type inputs (the original-mode rows are selectable for every input signal in the p. 258-260 table); whether telnet accepts them regardless is not tested. |
| Virtual | `MSVIRTUAL` | Front pair or headphones. |
| Dolby Surround | S2 `MSDOLBY AUDIO-DSUR`, S1 `MSDOLBY SURROUND` | Upmixer. Not with headphones or a front-only layout. |
| DTS Neural:X | `MSNEURAL:X` | Upmixer. Not when the input is Dolby (Digital, Digital Plus, TrueHD, Atmos), and not for DTS above 48 kHz. |
| DTS Virtual:X | `MSVIRTUAL:X` | Only when **no** height or ceiling speakers are in use. Not for Dolby input. |

### 1.2 Per input signal (decoders, and decoder plus upmixer)

"Native" is the decoder itself; the receiver chooses it from the stream and reports it. "Combo" is decoder plus an upmixer, reported as one name.

| Input signal | Native decoder (`MS` / reported) | Combos the manual lists |
|---|---|---|
| 2-channel (analog, PCM) | none | the 1.1 families above (Stereo is the default) |
| Dolby Digital | `DOLBY DIGITAL` (S2 also `DOLBY AUDIO-DD`) | + Dolby Surround (S2 `DOLBY AUDIO-DD+DSUR`, S1 `DOLBY D+DS`) |
| Dolby Digital Plus | S2 `DOLBY AUDIO-DD+`, S1 `DOLBY D+` | + Dolby Surround (S2 `DOLBY AUDIO-DD+ +DSUR`, S1 `DOLBY D+ +DS`); `DOLBY ATMOS` when the stream carries Atmos |
| Dolby TrueHD | S2 `DOLBY AUDIO-TRUEHD`, S1 `DOLBY HD` | + Dolby Surround (S2 `DOLBY AUDIO-TRUEHD+DSUR`, S1 `DOLBY HD+DS`); `DOLBY ATMOS` when Atmos |
| Dolby Atmos | `DOLBY ATMOS` (default) | needs a Surround Back, Front Height, Top, or Dolby Enabled layout, or Speaker Virtualizer (a later firmware) |
| DTS | `DTS SURROUND`, `DTS96/24`, `DTS ES DSCRT6.1`, `DTS ES MTRX6.1` (the two ES modes need surround back speakers) | `DTS+DSUR`, `DTS+NEURAL:X` (default), `DTS+VIRTUAL:X` |
| DTS-HD, DTS Express | `DTS HD` (hi-res), `DTS HD MSTR`, `DTS EXPRESS` | `DTS HD+DSUR`, `DTS HD+NEURAL:X` (default), `DTS HD+VIRTUAL:X` |
| DTS:X | `DTS:X`, `DTS:X MSTR` (default) | `DTS:X+VIRTUAL:X` |
| PCM multichannel | `MULTI CH IN`; `MULTI CH IN 7.1` (surround back speakers only; the receiver also reports it as `7.1IN`) | `M CH IN+DSUR`, `M CH IN+NEURAL:X`, `M CH IN+VIRTUAL:X` |

All `+Virtual:X` combos, and plain Virtual:X, are barred when a layout with any height speaker is used or headphones are on. All combos are barred with headphones. Neural:X and Virtual:X are barred for Dolby input. Direct, Pure Direct, Stereo, Auto and the original modes work with every input.

**Count: 17 selectable families (Dolby Surround once) and about 25 signal-dependent names: the native decoders plus their Dolby Surround, Neural:X and Virtual:X combos (some of them twins in the S1 and S2 spelling). The exact figure depends on how the receiver spells them.**

## 2. The driver's list, classified (113 entries in `driver.xml`)

The list was built from the **X2700H** sheet plus the older S1 names (`surround.lua` header: "which family this firmware reports is not known"). It does not know which names an X2600H uses.

| Class | Count | Entries |
|---|---|---|
| **A. Selectable families** | 14 + 4 = 18 entries (17 families) | Movie, Music, Game, Direct, Pure Direct, Stereo, Auto, MCH Stereo, Rock Arena, Jazz Club, Mono Movie, Matrix, Video Game, Virtual; Dolby Surround (two spellings: `DOLBY AUDIO-DSUR` and `DOLBY SURROUND`, one of which the receiver ignores), `NEURAL:X`, `VIRTUAL:X` |
| **B. Native decoders: depend on the input** | 8 | `DOLBY DIGITAL`, `DOLBY ATMOS`, `DOLBY AUDIO-DD+` or `DOLBY D+`, `DOLBY AUDIO-TRUEHD` or `DOLBY HD`, `DTS SURROUND`, `DTS HD`, `DTS HD MSTR`, `DTS:X` (each in the S1 or S2 spelling the receiver uses; the driver lists both spellings, so 10 entries) |
| **C. Reported state only (decoder plus upmixer), or needs layout the house lacks** | 24 entries, of which 8 are duplicates in the older spelling | `DTS+DSUR`, `DTS+NEURAL:X`, `DTS+VIRTUAL:X`, `DTS HD+DSUR`, `DTS HD+NEURAL:X`, `DTS HD+VIRTUAL:X`, `DTS:X MSTR`, `DTS:X+VIRTUAL:X`, `DTS96/24`, `DTS EXPRESS`, `DTS ES DSCRT6.1`, `DTS ES MTRX6.1`, `MULTI CH IN`, `MULTI CH IN 7.1`, `M CH IN+DSUR`, `M CH IN+NEURAL:X`, `M CH IN+VIRTUAL:X`; Dolby: `DOLBY AUDIO-DD`, `AUDIO-DD+DSUR`, `AUDIO-DD+ +DSUR`, `AUDIO-TRUEHD+DSUR`, `D+DS`, `D+ +DS`, `HD+DS`, `DOLBY AUDIO-DD+` (spelling twin) and similar |
| **D. Not on this model, or not possible** | 61 | **Dolby 31:** `DOLBY PRO LOGIC`, `PLII MV/MS/GM`, `PL2X C/M`, `PL2Z H`, `D EX`, and every `D+`/`D+ +`/`HD+` form of EX, PL2X, PL2Z and NEO:X (28), plus the three Dolby+`NEURAL:X` combos (Neural:X cannot be used with Dolby input). **DTS 23:** `NEO:6 C/M`, `NEO:X C/M/G`, every `+PL2X`, `+PL2Z H`, `+NEO:6`, `+NEO:X` combo for DTS and DTS HD, `DTS96 ES MTRX`, `DTS ES MTRX+NEURAL:X`, `DTS ES DSCRT+NEURAL:X`, `DTS ES 8CH DSCRT`. **Multichannel 7:** `M CH IN+DOLBY EX`, `+PL2X C/M`, `+PL2Z H`, `+NEO:X C/M/G`. |

The counts are exact for A + D (4 + 14 = 18 and 61) and for the total (113). Classes B and C together are **34** entries (113 - 18 - 61); the split between them follows the 8 decoder names plus their spelling twins, so treat the B/C boundary as a judgement, not a measurement.

**Net: of 113 entries, 61 can never be selected on this receiver (54%), and 34 only exist as a reported state or when the matching signal plays. 18 are always selectable.**

Notes on how the driver treats them today:
- `Set Surround Mode` (`dn/surface.lua`) offers every one of the 113 names, in the order of `surround.MODES`. The `SURROUND_MODE` variable's list (Navigator conditionals) is the same list.
- The driver sends `MS<wire>` for any entry. For Movie, Music, Game and Auto it does not wait for an echo (the receiver reports the decoder it picked). For the others it waits for the same text back (`surround.reports`); a refused mode simply never echoes.
- `SURROUND_MODE_CHANGED` fires only when the reported text resolves to a list entry (`surround.resolve`). Today a state such as `DOLBY ATMOS` resolves, but a family name the receiver prints in the other generation (S1 or S2) does not, so Navigator silently shows nothing.

## 3. Recommendation

**Principle.** The proxy's surround list and the "Set Surround Mode" list should hold only what a person can choose. What the receiver merely reports belongs in variables and the state, not in a pick list. A pick list entry that does nothing teaches users that the driver is broken.

### 3.1 The "Set Surround Mode" list and the proxy list (`surround_modes`)

Keep the **17 families** of 1.1 (Dolby Surround once), and add the **8 native decoders** of 1.2 as a second tier, so that the current mode (for example Dolby Atmos) is a list entry and Navigator can show it. That is **25 entries instead of 113** (88 dropped: 61 never, 27 state-only).

- Order: genre (Movie, Music, Game), Direct, Pure Direct, Stereo, Auto, Dolby Surround, DTS Neural:X, DTS Virtual:X, Multi Ch Stereo, Mono Movie, Rock Arena, Jazz Club, Matrix, Video Game, Virtual, then the decoders (Dolby Atmos, Dolby Digital, Dolby Digital Plus, Dolby TrueHD, DTS Surround, DTS-HD, DTS-HD MSTR, DTS:X).
- Keep the stock ids (D19/D20: Matrix 21603 ... MCH Stereo 21697). Never reuse an id: the ids of the 88 dropped entries are **retired**, kept in a table so old programming that used one can be reported ("mode not offered by this receiver") instead of silently repurposed.
- The decoders are only selectable while a matching stream plays. The program list should say so in the entry's name or the doc ("needs a matching signal"), or the command should answer "refused" when `MS?` shows another family. Selecting `Dolby Atmos` during a stereo PCM source does nothing on the receiver.
- Dolby Surround has two telnet spellings (S1, S2). The driver should **learn which the receiver uses**: send the S2 command, and if no echo comes within the set timeout, send the S1 spelling once and remember the result (per receiver, in the driver's saved state). This needs one telnet check on the real receiver; it was not done here.
- `DTS Virtual:X` should be offered only when the receiver has no height speaker configured, and the programmer should be told why it does nothing in this house (section 4). The same goes for any entry whose manual footnote needs a speaker layout (the two ES modes, Multi Ch In 7.1: need surround back; Virtual:X: needs no height).

### 3.2 Variables and state only

- The `SURROUND_MODE` variable keeps the receiver's own text for **every** mode (`DOLBY AUDIO-DD+ +DSUR`, `DTS HD+NEURAL:X`, `M CH IN+PL2X C` ...), unchanged, so programming can test any report with a text condition.
- A small second variable, `SURROUND_FAMILY`, should carry the mapped family for the 27 state-only names (for example `DTS HD+NEURAL:X` -> `DTS Neural:X`, `DOLBY AUDIO-DD+ +DSUR` -> `Dolby Surround`, `DSD DIRECT` -> `Direct`), so that "if the surround is Neural:X" works whatever decoder precedes it. The signal's format (Dolby Atmos, Dolby TrueHD, DTS:X ...) is available as `General > Information` over the web interface (`SoundMode`, `InputSignal`) and could become a read-only variable, since telnet does not report the input signal's format on its own.
- The 61 never-selectable names stay in `surround.resolve` as aliases (so an older receiver, or a firmware that reports one, still shows a value) but are not in any pick list.

### 3.3 The surround list in Navigator

- The `surround_modes` capability is a static list read when the driver loads. It cannot change with the input signal. So it must be the **union** of what can ever be chosen (25 entries), not what is available this second.
- When the receiver reports a name outside the 25 (a combo), `SURROUND_MODE_CHANGED` should send the id of the **nearest listed entry**: a combo maps to its upmixer family (`DTS HD+NEURAL:X` -> DTS Neural:X), a native-decoder variant maps to its decoder, `DSD DIRECT` to Direct. Today Navigator would show no selection for these.
- Next and Previous Surround Mode (`MSRIGHT`, `MSLEFT`, and `PULSE_SUR_UP`) cycle the receiver's own list, which is the receiver's choice of modes for the current signal. They are already correct and need no list. They are the right way to step through "what works now".

### 3.4 Cost and risk

A change to the capability list is a `<capabilities>` change: Composer asks to restart Director, and the owner must reboot the controller from System Manager before the new list loads. Do it once, with the other capability changes of the release. Dropping entries cannot break a driver that never offered them, but any programming that used a dropped id must be listed by the retirement table.

## 4. The probe (2026-12-13)

HTTP GET only: `formMainZone_MainZoneXmlStatusLite.xml`, `formMainZone_MainZoneXml.xml`, `formiPhoneAppDirect.xml?MS?`, and `https://10.0.2.170:10443/ajax/<menu>/get_config?type=N` for `speakers` 1 to 14, `audio` 1, 4 and 9, and `general` 12. Telnet port 23 was not touched. Nothing was written.

**Current mode.** Web Setup, General > Information: sound mode **Dolby Atmos**, input signal **Dolby Atmos**, sample rate "None", source Media Player, 4K 60 Hz Dolby Vision. The telnet `MS?` text was not read (port 23 is held by the running driver).

**Other answers.**
- `formMainZone_MainZoneXmlStatusLite.xml` answers but carries only power, source, volume and mute: no surround.
- `formMainZone_MainZoneXml.xml` answers **403 Forbidden**.
- `formiPhoneAppDirect.xml?MS?` answers with an empty body (HTTP query is not honoured for `MS`).
- So **the web interface is the only read-only way to see the sound mode without telnet**: General > Information `SoundMode`.

**Speaker layout (Speakers menu, type numbers in the websetup inventory).**

| Setting | Value read | Meaning (from the page's own scripts) |
|---|---|---|
| Amp Assign, Assign Mode | 5 | **Front Height** assigned (the amp channels not used for surround back drive the front height speakers) |
| Speaker Config, Front | 3 | Large |
| Speaker Config, Center | 3 | Large |
| Speaker Config, Surround | 2 (index 3) | Small |
| Speaker Config, Front Height | 2 (index 7) | Small |
| Speaker Config, Surround Back | not present | none |
| Speaker Config, index 2 (Subwoofer) | 5 | **No** (listed choices Yes / No). Uncertain: the distances and levels menus also list entries at the subwoofer's index. |
| Bass: Subwoofer Mode | 1 | LFE (shown greyed) |
| Audyssey: MultEQ | 1, Dynamic EQ and Dynamic Volume settings present | calibration seems to have been run |

**So the house is a 5-channel bed with 2 front height speakers (5.0.2 or 5.1.2).** There are no surround back speakers, no top front or top middle, and no Dolby Atmos Enabled speakers.

What that means for the lists:
- **Dolby Atmos and DTS:X work** (front height is a height layout; the live status confirms Atmos).
- **DTS Virtual:X, `DTS+VIRTUAL:X`, `DTS HD+VIRTUAL:X`, `DTS:X+VIRTUAL:X` and `M CH IN+VIRTUAL:X` cannot be used here.** The manual bars them when any height speaker is in use. The Surround Parameter menu also shows its Virtualizer entries as not on this model (`display="1"`).
- **`DTS ES DSCRT6.1`, `DTS ES MTRX6.1` and `MULTI CH IN 7.1` cannot be used here:** they need surround back speakers.
- Dolby Surround and DTS Neural:X upmix to the 5.x.2 layout and are available.
- The Surround Parameter menu shows no IMAX, no Auro-3D, no Speaker Virtualizer and no DTS Neural:X settings on this firmware (`display="1"`, meaning "not on this model"). That agrees with the manual.

## 5. Uncertain

1. **Which Dolby spelling the X2600H reports** (S1 `DOLBY SURROUND`, `DOLBY D+DS` or S2 `DOLBY AUDIO-DSUR`, `DOLBY AUDIO-DD+DSUR`). The manual does not give telnet names. A telnet `MS?` while Dolby, DTS and 2-channel sources play would settle it: **someone with the telnet link, not this read-only pass.** Until then, the driver is right to keep both as aliases.
2. Whether the receiver **accepts** a telnet `MS` for a decoder or combo name that the manual shows only as signal-dependent. The protocol sheets list them as settable; the manual says they are chosen from the input. Not tested.
3. The subwoofer line of the Speaker Config (value 5 read as "No"). The page's code names value 5 `No` but the distance and level menus list a subwoofer entry; the real sub setup should be confirmed from the front panel or the web page before anything relies on it.
4. The B/C split in section 2 follows the telnet generation and is a judgement; A (18) and D (61) are firm.
5. The telnet sheets' names for Direct (`DSD DIRECT`) and `7.1IN` come from the inventory, not from a real report.

## Addendum (#57 review, 2026-12-13)

- **Commandable combinations (SM2):** all 42 entries are offered in Set
  Surround Mode as the protocol sheets give them. Hardware has not shown
  which `MS` combination names the X2600H accepts as commands; those it
  only reports would end in Last Refused after 5 s. The first hardware
  check of the feature records which are accepted. Any it refuses become
  "reported only, not in the list" here.
- **Speaker Config:** read on the house receiver (menu `speakers`, type 3).
  Index 0 front, 1 center, 2 subwoofer, 3 surround and 7 front height were
  seen. Index 4 for surround back is assumed, so an absent index 4 is
  unknown and never gates.
