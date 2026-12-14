# Surround modes: the contract (#57)

Owner's decisions, 2026-12-13. The research is in
[research/surround-modes-2026-12-13.md](research/surround-modes-2026-12-13.md)
(the manual, the protocol sheet and a read-only probe of the receiver).
Today's tables are in `src/realavr_x2600h/dn/surround.lua` and the handlers in
`dn/sound.lua`.

## Decision index

| # | Decision |
|---|---|
| SM1 | What the Navigator surround list holds |
| SM2 | What is programmable |
| SM3 | Movie, Music and Game are category recalls, not modes |
| SM4 | Modes the X2600H does not have leave the selectable lists; ids stay reserved |
| SM5 | The speaker layout is read and gates modes; nothing is removed for one house |
| SM6 | How often the layout is read |
| SM7 | What reporting does |

## SM1 The Navigator surround list (`<surround_modes>` in driver.xml)

The list is static: the SDK documents no way to change a receiver's
surround list at run time, so we do not try. It holds, in this order:

1. **The model's selectable modes:** Direct, Pure Direct, Stereo, Auto,
   Standard, Dolby Digital, DTS Surround, Multi Ch Stereo, Rock Arena, Jazz
   Club, Mono Movie, Matrix, Video Game, Virtual, Dolby Surround, DTS
   Neural:X, DTS Virtual:X.
   - Standard, Dolby Digital and DTS Surround are kept as in Denon's driver:
     they ask the receiver for its native decoding of the signal.
   - Check each one against the manual's list in the research doc; a mode
     the manual lacks does not go in.
   - **Standard is out** (decided at the #57 review): the X2600H's manual
     has no mode by that name. It is the stock driver's name for the
     receiver's native decoding, which Auto, Dolby Digital and DTS Surround
     already cover. RealAVR never had an id for it, so nothing breaks.
2. **The Quick Selects: removed from the list** (owner, 2026-12-13, #64,
   after seeing build 64): they stay as Programming commands only.
   **Original text:** **The Quick Selects,** as Denon's driver does: Quick Select 1-4 and Zone 2
   Quick Select 1-4. The X2600H has 4 per zone, not 5. Choosing one recalls
   that Quick Select (the existing Quick Select Recall wire commands); it
   does not change any surround mode.
3. **Not listed:** Movie, Music and Game (SM3). Nor Denon's driver's
   tone shortcuts (bass, treble and balance up and down, tone control on and
   off), because RealAVR declares real tone controls instead.

**Ids.**
- Keep every id RealAVR uses today for a mode that stays.
- New entries (the Quick Selects, any mode new to the list) take fresh ids
  that do not collide with any id ever used.
- The Quick Select entries are not modes: `SURROUND_MODE_CHANGED` never
  reports them.

## SM2 Programming

- **"Set Surround Mode"** lists every mode the X2600H supports according to
  the manual, at model level:
  - the SM1 modes;
  - the native decoders and the decoder-plus-upmixer combinations a
    programmer can ask for (for example DTS + Neural:X, Multi Ch In,
    Multi Ch In 7.1, DTS ES Discrete 6.1);
  - modes that need particular speakers, which stay (SM5).
  The agent decides which combinations are commandable over telnet, using
  the protocol inventory. Where a combination is only reported and never
  commanded, it is not in the list; say so in the research doc.
- **"Recall Sound Category"** (Movie, Music, Game) is a separate command
  (SM3).
- **"Next Surround Mode" / "Previous Surround Mode"** stay. They step
  through what the receiver allows for the current signal (its own
  `MSLEFT`/`MSRIGHT`-style stepping, as today).
- Variables, events and conditionals on the current mode keep working.
  Add a variable **SOUND_CATEGORY** (Movie, Music, Game, Pure, or empty)
  only if the receiver reports it. The research says `GetSoundMode` over
  HTTP and possibly a telnet answer do; verify against the protocol
  inventory and do not invent a report.

## SM3 Movie, Music and Game

On the X2600H these are not surround modes. Each recalls the last real mode
the owner chose while in that category (the manual's behaviour; see the
research doc).

- They are programmable (SM2) as "Recall Sound Category" (`MSMOVIE`,
  `MSMUSIC`, `MSGAME`).
- They are **not** in the Navigator surround list.
- No custom Navigator buttons: the receiver proxy has no documented custom
  buttons. If one is wanted later, it is a separate feature.
- A recall is confirmed by the mode the receiver then reports, not by an
  echo of the category (D17 echo rules: the expected echo is "any mode").
- **Existing ids 21630 Movie, 21631 Music and Game's id:**
  - they leave the Navigator list;
  - a SET_SURROUND_MODE that still arrives with one of them (from old
    programming) performs the category recall rather than failing.

## SM4 Modes the model does not have

The following leave both selectable lists:
- every entry the research doc classes as "never selectable on the
  X2600H": Pro Logic, PLII/IIx/IIz, Neo:6, Neo:X, EX, Dolby+Neural:X,
  multichannel+PL/Neo, Wide Screen, Super Stadium, Classic Concert, Auro.

Their ids are reserved, never reused. The parser still maps their names to
those ids, so a report of one (unlikely) still shows a name. A
SET_SURROUND_MODE with a retired id is refused with an info line and Last
Refused "Surround mode not on this model".

## SM5 Speaker layout gates modes

The driver reads the receiver's speaker configuration from the Web Setup,
using the same `dn/websetup.lua` transport the on-screen displays use. The
research doc names the menu and type that answered: the Speaker Config
rows for front, center, surround, surround back, height and subwoofer.

From the layout it derives which modes the receiver will refuse, per the
manual:
- Virtual:X and every +Virtual:X combination need no height speakers.
- DTS ES Discrete/Matrix 6.1 and Multi Ch In 7.1 need surround back
  speakers.
- Add any other rule the manual states; cite its page in a code comment.

A gated mode, asked for from programming or from the Navigator list:
- is **not sent**;
- sets Last Refused to "<mode>: needs <what>", for example "DTS Virtual:X:
  needs no height speakers";
- logs an info line.

**Unknown layout:** the layout is unknown when Web Setup is unreadable
(Setup Lock 423, an HTTP error, not yet read). Then nothing is gated: the
receiver decides. Never block on a guess.

A new read-only property, **Speaker Layout**, shows the layout in plain
words, for example "5.1.2: front, center, surround, front height,
subwoofer", or "Not read: <reason>".

## SM6 When the layout is read

Speaker configuration is not reported over telnet, so it must be read.
Cadence, slowest that works (shared rule: minimize polling):
- at every connect, after the connect read;
- at every main-zone power-on, 15 s after it so it stays out of the
  power-on path and the input selection;
- every 6 hours while connected;
- when Composer's Refresh State action runs.

A changed layout updates the property and the gate, and logs one info line.
A failed read keeps the last good layout, and shows the error in the
property only if no layout was ever read.

## SM7 Reporting

`SURROUND_MODE_CHANGED` keeps reporting what the receiver says.
- The proxy is sent only ids that its Navigator list holds (amended at the
  #57 review, M1): the Navigator knows no other id, so Dolby Atmos would
  otherwise show as nothing.
- A reported Navigator mode reports its own id.
- A reported mode outside the Navigator list reports the entry it belongs
  to. Its upmixer comes first: `+DSUR` → Dolby Surround, `+NEURAL:X` →
  DTS Neural:X, `+VIRTUAL:X` → DTS Virtual:X. Otherwise its decoder family:
  Dolby (Atmos, TrueHD, DD+) → Dolby Digital, DTS (DTS-HD, DTS:X, ES) →
  DTS Surround. Plain multichannel PCM → Auto.
- A reported name that is in no list (a state-only combination, or a
  spelling the sheets lack) first resolves to the decoder it starts with,
  then to that decoder's Navigator entry.
- The exact text still goes to the existing surround variable and to the
  Programming conditional, unchanged.
- **Echo of an upmixer** (#57 review M2): choosing Dolby Surround, DTS
  Neural:X or DTS Virtual:X waits for any report that names the upmixer
  (`DOLBY AUDIO-DD+DSUR` counts for Dolby Surround), because the receiver
  puts the stream's decoder in front.

## Compared with the stock Denon driver

| Area | Denon's driver | RealAVR | Why |
|---|---|---|---|
| Base list | 22 modes in its Navigator list | Kept, the base | the base |
| Modes it lists that the X2600H lacks | Wide Screen, Super Stadium, Classic Concert, Auro-3D, Auro-2D | Leave the list (SM4) | Not on this model, per the manual |
| Upmixers | Missing: Dolby Surround, Neural:X, Virtual:X | Added | The manual lists them as the model's upmixers |
| Movie, Music, Game | In its surround list | Programming only (SM3) | Owner's decision: they are category recalls, not modes |
| Quick Selects in the list | Yes, 5 per zone, 3 zones | No: Programming only, 4 per zone, 2 zones (#64) | Owner's decision after seeing the list; the X2600H has 4 per zone and two zones |
| Tone shortcuts in the list | Yes | No | RealAVR declares real tone controls |
| Speaker gating | None | SM5 | Owner's request |

## Control4 guidelines

- **The surround list is what a user can choose.** Entries that do nothing
  are left out (SM4).
- **Feedback comes from the receiver** (repo rule). A refused mode is
  reported in Last Refused, never shown as selected.
- **A `<capabilities>` change.** The new list needs a controller reboot from
  System Manager after the update. The changelog and the brief say so.

## Done

Specs for:
- the lists;
- the category recall (including old ids 21630/21631/Game arriving as
  SET_SURROUND_MODE);
- the gate (gated, ungated, unknown layout);
- the layout parsing from recorded Web Setup answers. The fake runtime
  serves them; put recorded XML under `tests/fixtures/`, with no private
  data.

Also: `tools/check.sh` passes; the manual's chapters 7, 11 and 12 are
updated; a CHANGELOG line is added.
