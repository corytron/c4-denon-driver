# Surround modes review (#57, PR #59)

One reviewer, 2026-12-13, diff `main...feature/surround-modes-57` (one commit, 35785f1), against `docs/surround-design.md` (SM1-SM7) and `docs/research/surround-modes-2026-12-13.md`. `busted tests`: 1231 successes, 0 failures. `tools/check.sh`: all checks passed (luacheck, busted, ruff, python tests, surface, frozen surface, private data, build). Nothing was run on hardware.

**Counts:** 0 blocker, 2 major, 6 minor, 4 nit.

**Checked and found correct:**
- Ids: every id of a mode that stays is the first list's id. The Quick Selects take 31001-31008, clear of 30001-30097 and the 216xx ids. The 61 retired entries match the research's class D, and every retired name resolves to some listed decoder. Twin (S1) ids command the listed mode.
- Quick Selects are never reported: `resolve` looks only at `BY_WIRE` and the retired names, never at the Quick Select records.
- Old ids through `SET_SURROUND_MODE`:
  - 21630, 21631 and 21632 recall the category.
  - A retired id is refused with Last Refused "Surround mode not on this model".
  - An id nobody used is refused with an info line only.
- The gate runs for the Navigator and for Programming alike, because both reach `HANDLERS.SET_SURROUND_MODE`. An unknown or "unknown" value is neither `present` nor `absent`, so it never blocks, and a nil layout gates nothing.
- Web Setup: one `web:host()` per read; a 423 becomes "Setup Lock is on at the receiver"; the shared `dn.websetup` queue serialises the speaker read with the on-screen display's reads.
- Timers: `stop()` and a non-connected `on_connection` both cancel the one-shot and the 6-hour timer. The power-on read waits 15 s, and the connect read waits 1 s after the connect read ends.
- `<surround_modes>` in driver.xml is generated from `M.NAVIGATOR` (the `surface` check passes); the Programming list, the `SURROUND_MODE` conditional and the manual all say 42 modes and 24 Navigator entries, and the count is 42 and 24.
- Lua 5.1: no `goto`, bit operators, `table.unpack` or integer division in the new code. Chained `gsub` calls are parenthesised.

## Major

### M1 The Navigator is sent ids it does not list, so the current mode can show as nothing
- **Where:** `src/realavr_x2600h/dn/sound.lua:284-294` (`_notify_surround`), `src/realavr_x2600h/dn/surround.lua:303-322` (`find`, `resolve`); text of SM7.
- **Scenario:** The house plays Dolby Atmos (the research probe found exactly that). The receiver reports `DOLBY ATMOS`. `resolve` returns the Set Surround Mode entry 30008, which is not in the 24-entry Navigator capability, and `SURROUND_MODE_CHANGED` carries `SURROUND_MODE = 30008`. The same happens for TrueHD, DTS-HD Master Audio, DTS:X and every decoder or combination that is in `M.MODES` but not `M.NAVIGATOR`. The old list had all of these, so Navigator showed a selection; now the Navigator receives an id it was never given and (unverified; the SDK documents no behaviour) probably shows nothing for the commonest states. The research (section 3.3) asked for "the id of the nearest listed entry" for names outside the Navigator list.
- **Note:** SM7 as written ("in the Set Surround Mode list reports its own id") describes this, so the code follows the contract. The contract text is the problem.
- **Fix:** amend SM7 so that a mode that is not in the Navigator list reports the Navigator entry it belongs to (Atmos and the Dolby decoders to Dolby Digital or Dolby Surround, DTS decoders to DTS Surround, `+NEURAL:X` to DTS Neural:X, `+VIRTUAL:X` to DTS Virtual:X). Send that id to the proxy, and keep the exact text in the `SURROUND_MODE` variable. Or confirm on hardware what Navigator does with an unlisted id.

### M2 Choosing an upmixer from a stream sets an echo that never matches, so Last Refused is raised for a mode that worked
- **Where:** `src/realavr_x2600h/dn/sound.lua:213` with `src/realavr_x2600h/dn/surround.lua:327-338` (`reports`); the entries at `surround.lua:136` (Dolby Surround), `:137` (NEURAL:X), `:138` (VIRTUAL:X).
- **Scenario:** Dolby Digital plays and the user picks Dolby Surround in Navigator. The driver sends `MSDOLBY AUDIO-DSUR` and expects `DOLBY AUDIO-DSUR` or `DOLBY SURROUND`. The receiver, which per the research (section 1.2) reports decoder plus upmixer as one name, answers `DOLBY AUDIO-DD+DSUR`. No echo matches within 5 s and Last Refused reads "Surround mode at ...", although the mode took effect. The same applies to DTS Neural:X (`DTS+NEURAL:X`, `DTS HD+NEURAL:X`) and DTS Virtual:X. Only Auto is exempt (`PICKS_DECODER`). The manual says this is unconfirmed on hardware.
- **Fix:** for the upmixer entries, accept any report whose text ends in that upmixer, or treat them like Auto and wait for no echo.

## Minor

### m1 SM7's "nearest listed entry" covers only retired names
- **Where:** `src/realavr_x2600h/dn/surround.lua:315-322`.
- **Scenario:** A report that is in no list at all (not even among the 113), for example `DOLBY ATMOS+DSUR` or any spelling the X2600H firmware uses that the sheets lack, returns nil: no notification, the conditional shows nothing. SM7 says a name in no list reports the id of the decoder it starts with. The `NEAREST` prefix rules would handle it; `resolve` applies them only to `RETIRED_BY_WIRE` entries.

### m2 The Speaker Config indexes and "absent means none" are guesses that can block
- **Where:** `src/realavr_x2600h/dn/speakers.lua:26` (index 4 = surround back is ASSUMED), `:72-74` (a missing group becomes "none"), `:118-121` (the gate).
- **Scenario:** A house with real surround back speakers whose Speaker Config lists them at an index other than 4 (the house has indexes 0-3 and 7 only). The group is read as "none", so DTS-ES Discrete and Matrix 6.1 and Multi Ch In 7.1 are refused, with Last Refused "needs surround back speakers", although the receiver would accept them. SM5 says never to block on a guess. The code comment admits the assumption; the gate does not treat it as unknown.
- **Fix:** gate `surround_back` only when the entry was read as "none", or when the page held an index-4 entry. Treat a page with an unmapped index (5, 6 and 8 or more) as partly unknown for the groups it may hold.

### m3 The 6-hour read chain dies when a read is skipped, and a replaced receiver keeps the old layout
- **Where:** `src/realavr_x2600h/dn/speakers.lua:166-177` (`_periodic`), `:222-232` (`_read`), `src/realavr_x2600h/driver.lua` (the `Confirm New Receiver` action).
- **Scenario:** The periodic timer fires while the identity check blocks (`ctx.blocked()` true). `_read` returns before it calls `_periodic()`, so no further periodic read is armed. `Confirm New Receiver` does not call `speakers`, so no read happens until a reconnect or a power-on. In the meantime the old receiver's layout in `self.current` still gates modes, and `Speaker Layout` still shows it. A failed read of the new receiver (Setup Lock) also keeps the old layout, by design (SM6), but then the layout belongs to another receiver.
- **Fix:** re-arm the periodic timer before the early returns, call `speakers:refresh()` after the identity is confirmed, and drop `current` when the receiver is confirmed as different.

### m4 SM2: "say so in the research doc" is not done
- **Where:** `docs/research/surround-modes-2026-12-13.md` section 5 item 2; `src/realavr_x2600h/dn/surround.lua:121-166`.
- **Detail:** The contract left it to the agent to decide which combinations are commandable and to record the rest as "reported only, not in the list". All 42 entries are in the list as commandable; the research says only "not tested" and the code takes the protocol sheets' word. The manual (chapter 7, "Surround status") admits it is unconfirmed. If the receiver rejects a signal-dependent `MS` name, those entries end in Last Refused after 5 s. Record the decision and the evidence, or mark the entries the manual says the receiver chooses by itself.

### m5 "Standard" is in SM1 but not in the code
- **Where:** `docs/surround-design.md` lines 26-31; `src/realavr_x2600h/dn/surround.lua:121-137`; `src/realavr_x2600h/www/documentation.html` chapter 7 ("Standard, Movie, Music and Game are not in this list (see below)").
- **Detail:** SM1 lists Standard and says to keep it as in Denon's driver. The code has no Standard (the first list had none, so there is no id, and the research gives no `MS` text for it). The omission may be right, but nothing explains it, and the manual says "see below" with no explanation below. Either decide in the contract that Standard stays out, or add it with a fresh id.

### m6 The speaker fixtures are synthetic, not recorded
- **Where:** `tests/fixtures/speakers_*.xml` (500 bytes each, hand-made), `src/realavr_x2600h/dn/speakers.lua:51-57`.
- **Detail:** The contract asks for parsing "from recorded Web Setup answers". The real page has `display` and `gray` attributes (the research saw `display="1"`) and carries the lists for each speaker; the fixtures do not. The parser needs a bare `<Value>` and a `<Speaker index="N">` open tag. If the real `<Value>` has attributes, nothing parses and the layout stays unknown. That is safe, but the feature then never works. Also `websetup.MAX_BODY` is 16384 and the real page's size is unknown. Record one real answer (strip nothing private; it has none) and add a spec against it.

## Nit

- **n1** `docs/surround-design.md` SM3 asks for the category's echo to be "any mode" (a pending set that clears on any report). The code sends the category with no pending (`sound.lua:197-201`, `surface.lua:560-567`), as it does for Auto. Both are valid, but a category recall that the receiver ignores gives no Last Refused; the manual says so ("nothing says the recall worked until it does").
- **n2** The manual says saved Programming naming Wide Screen, Super Stadium, Classic Concert or Auro-3D is refused with "Surround mode not on this model" (`documentation.html` chapter 7). Those names were never in RealAVR's first list, so no such Programming exists. An unknown name or id is refused with an info line only (`sound.lua:181-182`), with no Last Refused. Reword, or set Last Refused there too.
- **n3** The Dolby Surround combinations (`DTS+DSUR`, `DTS HD+DSUR`, `M CH IN+DSUR`, the Dolby ones) have no `needs = "more_than_front"` (`surround.lua:136` against `:141-168`), though plain Dolby Surround has. On a front-only layout the combos are sent and the receiver decides; nothing is blocked wrongly.
- **n4** A failed first read has no retry: if the receiver's web server is not up 15 s after power-on, the layout stays "Not read" until the next 6-hour read, a power-on or Refresh State (`speakers.lua:178-188`). It follows SM6 ("slowest that works") but costs the gate for hours.
