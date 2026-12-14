-- RealAVR: the surround mode lists (D20, SM1-SM4 of docs/surround-design.md): ids, names, wire text, aliases,
-- the Navigator capability XML and the Set Surround Mode list.
-- Copyright 2026 Cory Fair. Apache-2.0.
--
-- Contract: docs/surround-design.md (#57); docs/stage3-design.md section 2.1; docs/design.md D19, D20.
-- Research: docs/research/surround-modes-2026-12-13.md (the manual's modes per signal, section 1).
-- Wire names: docs/research/denon-protocol-inventory.md section 7 (the X2700H list "S2", with the older
-- "S1" Dolby spellings kept as report aliases, because which family this firmware reports is not known).
-- Capability shape: docs-driverworks-fundamentals 26.5_jumpstart/_3-Configuration.md (the only page that
-- shows a surround_modes capability: concatenated <surround_mode><id/><name/></surround_mode> elements);
-- 12_capabilities and the receiver capability pages only name has_*_surround_mode_select.
-- Proxy commands: 21_receiver_proxy_commands _46 SET_SURROUND_MODE (by id), _35 PULSE_SUR_UP (cycle).
--
-- Three lists:
--   M.NAVIGATOR  what the proxy's static surround_modes capability holds (SM1): the model's selectable modes
--                (the Quick Selects left it in #64: Programming only).
--   M.MODES      what Set Surround Mode offers (SM2): the Navigator modes plus the native decoders and the
--                decoder-plus-upmixer combinations the manual lists for this model.
--   (retired)    every other entry of the first 113-entry list (SM4): the id stays reserved, the name still
--                maps, a command for it is refused.
-- Movie, Music and Game are category recalls (SM3): records of kind "category", in no list.
--
-- IDS ARE PERMANENT (D19): the ids of the first list (LEGACY below, in its order) never change meaning and
-- are never reused. The Quick Selects take 31001 up, clear of everything the first list used (30001-30097).

local M = {}

M.NEXT = "MSRIGHT"
M.PREVIOUS = "MSLEFT"
M.QUICK_FIRST_ID = 31001
M.QUICK_PER_ZONE = 4 -- the X2600H has 4 per zone (probe-2026-12-08)

-- Every entry the driver ever listed (113), in its first order: { id, wire text }.
local LEGACY = {
	{ 21630, "MOVIE" }, { 21631, "MUSIC" }, { 21632, "GAME" },
	{ 21618, "DIRECT" }, { 21695, "PURE DIRECT" }, { 21606, "STEREO" },
	{ 21633, "AUTO" }, { 21697, "MCH STEREO" }, { 21605, "ROCK ARENA" },
	{ 21604, "JAZZ CLUB" }, { 21609, "MONO MOVIE" }, { 21603, "MATRIX" },
	{ 21607, "VIDEO GAME" }, { 21608, "VIRTUAL" }, { 21619, "DOLBY DIGITAL" },
	{ 30001, "DOLBY PRO LOGIC" }, { 30002, "DOLBY PLII MV" }, { 30003, "DOLBY PLII MS" },
	{ 30004, "DOLBY PLII GM" }, { 30005, "DOLBY PL2X C" }, { 30006, "DOLBY PL2X M" },
	{ 30007, "DOLBY PL2Z H" }, { 30008, "DOLBY ATMOS" }, { 30009, "DOLBY AUDIO-DSUR" },
	{ 30010, "DOLBY AUDIO-DD" }, { 30011, "DOLBY D EX" }, { 30012, "DOLBY D+PL2X C" },
	{ 30013, "DOLBY D+PL2X M" }, { 30014, "DOLBY D+PL2Z H" }, { 30015, "DOLBY AUDIO-DD+DSUR" },
	{ 30016, "DOLBY D+NEO:X C" }, { 30017, "DOLBY D+NEO:X M" }, { 30018, "DOLBY D+NEO:X G" },
	{ 30019, "DOLBY AUDIO-DD+NEURAL:X" }, { 30020, "DOLBY AUDIO-DD+" }, { 30021, "DOLBY D+ +EX" },
	{ 30022, "DOLBY D+ +PL2X C" }, { 30023, "DOLBY D+ +PL2X M" }, { 30024, "DOLBY D+ +PL2Z H" },
	{ 30025, "DOLBY AUDIO-DD+ +DSUR" }, { 30026, "DOLBY D+ +NEO:X C" }, { 30027, "DOLBY D+ +NEO:X M" },
	{ 30028, "DOLBY D+ +NEO:X G" }, { 30029, "DOLBY AUDIO-DD+ +NEURAL:X" }, { 30030, "DOLBY AUDIO-TRUEHD" },
	{ 30031, "DOLBY HD+EX" }, { 30032, "DOLBY HD+PL2X C" }, { 30033, "DOLBY HD+PL2X M" },
	{ 30034, "DOLBY HD+PL2Z H" }, { 30035, "DOLBY AUDIO-TRUEHD+DSUR" }, { 30036, "DOLBY HD+NEO:X C" },
	{ 30037, "DOLBY HD+NEO:X M" }, { 30038, "DOLBY HD+NEO:X G" }, { 30039, "DOLBY AUDIO-TRUEHD+NEURAL:X" },
	{ 30040, "DOLBY SURROUND" }, { 30041, "DOLBY D+DS" }, { 30042, "DOLBY D+" },
	{ 30043, "DOLBY D+ +DS" }, { 30044, "DOLBY HD" }, { 30045, "DOLBY HD+DS" },
	{ 21620, "DTS SURROUND" }, { 30046, "DTS NEO:6 C" }, { 30047, "DTS NEO:6 M" },
	{ 30048, "DTS NEO:X C" }, { 30049, "DTS NEO:X M" }, { 30050, "DTS NEO:X G" },
	{ 30051, "NEURAL:X" }, { 30052, "VIRTUAL:X" }, { 30053, "DTS ES DSCRT6.1" },
	{ 30054, "DTS ES MTRX6.1" }, { 30055, "DTS+PL2X C" }, { 30056, "DTS+PL2X M" },
	{ 30057, "DTS+PL2Z H" }, { 30058, "DTS+DSUR" }, { 30059, "DTS96/24" },
	{ 30060, "DTS96 ES MTRX" }, { 30061, "DTS+NEO:6" }, { 30062, "DTS+NEO:X C" },
	{ 30063, "DTS+NEO:X M" }, { 30064, "DTS+NEO:X G" }, { 30065, "DTS+NEURAL:X" },
	{ 30066, "DTS+VIRTUAL:X" }, { 30067, "DTS ES MTRX+NEURAL:X" }, { 30068, "DTS ES DSCRT+NEURAL:X" },
	{ 30069, "DTS ES 8CH DSCRT" }, { 30070, "DTS EXPRESS" }, { 30071, "DTS HD" },
	{ 30072, "DTS HD MSTR" }, { 30073, "DTS HD+PL2X C" }, { 30074, "DTS HD+PL2X M" },
	{ 30075, "DTS HD+PL2Z H" }, { 30076, "DTS HD+DSUR" }, { 30077, "DTS HD+NEO:6" },
	{ 30078, "DTS HD+NEO:X C" }, { 30079, "DTS HD+NEO:X M" }, { 30080, "DTS HD+NEO:X G" },
	{ 30081, "DTS HD+NEURAL:X" }, { 30082, "DTS HD+VIRTUAL:X" }, { 30083, "DTS:X" },
	{ 30084, "DTS:X MSTR" }, { 30085, "DTS:X+VIRTUAL:X" }, { 30086, "MULTI CH IN" },
	{ 30087, "MULTI CH IN 7.1" }, { 30088, "M CH IN+DOLBY EX" }, { 30089, "M CH IN+PL2X C" },
	{ 30090, "M CH IN+PL2X M" }, { 30091, "M CH IN+PL2Z H" }, { 30092, "M CH IN+DSUR" },
	{ 30093, "M CH IN+NEO:X C" }, { 30094, "M CH IN+NEO:X M" }, { 30095, "M CH IN+NEO:X G" },
	{ 30096, "M CH IN+NEURAL:X" }, { 30097, "M CH IN+VIRTUAL:X" },
}

-- The Navigator names of the stock driver's modes, as the first list showed them (the other entries had their
-- wire text as their name). Only used to find an id from a name an older Programming command stored.
local LEGACY_NAMES = {
	["MATRIX"] = "Matrix", ["JAZZ CLUB"] = "Jazz Club", ["ROCK ARENA"] = "Rock Arena", ["STEREO"] = "Stereo",
	["VIDEO GAME"] = "Video Game", ["VIRTUAL"] = "Virtual", ["MONO MOVIE"] = "Mono Movie", ["DIRECT"] = "Direct",
	["DOLBY DIGITAL"] = "Dolby Digital", ["DTS SURROUND"] = "DTS Surround", ["MOVIE"] = "Movie",
	["MUSIC"] = "Music", ["GAME"] = "Game", ["AUTO"] = "Auto", ["PURE DIRECT"] = "Pure Direct",
	["MCH STEREO"] = "MCH Stereo",
}

local LEGACY_ID = {}
for _, e in ipairs(LEGACY) do
	LEGACY_ID[e[2]] = e[1]
end

-- Other texts the receiver reports for a listed mode (upper case) -> its wire text. Nothing else resolves
-- to a listed mode except through the nearest-entry rules below.
--   DSD DIRECT, DSD PURE DIRECT: INV section 7 (reported for DSD).
--   7.1IN: the event-only report of INV section 7 for multi-channel input.
--   The S1 spellings of the Dolby decoders (older sheet): the first list had them as entries of their own,
--   so their old ids command the listed mode (twin_ids below).
M.ALIASES = {
	["DSD DIRECT"] = "DIRECT",
	["DSD PURE DIRECT"] = "PURE DIRECT",
	["7.1IN"] = "MULTI CH IN 7.1",
	["DOLBY AUDIO-DD"] = "DOLBY DIGITAL",
	["DOLBY SURROUND"] = "DOLBY AUDIO-DSUR",
	["DOLBY D+DS"] = "DOLBY AUDIO-DD+DSUR",
	["DOLBY D+"] = "DOLBY AUDIO-DD+",
	["DOLBY D+ +DS"] = "DOLBY AUDIO-DD+ +DSUR",
	["DOLBY HD"] = "DOLBY AUDIO-TRUEHD",
	["DOLBY HD+DS"] = "DOLBY AUDIO-TRUEHD+DSUR",
}

-- The sheet's typo of a retired name (INV section 7).
local TYPOS = { ["DOLBY AUDIO-DD+ +NERUAL:X"] = "DOLBY AUDIO-DD+ +NEURAL:X" }

-- ---------------------------------------------------------------------
-- the modes: { wire, name, needs, nav }
--   needs: what the speaker layout must have or lack for the receiver to accept the mode (dn.speakers gate):
--          "no_height" (Virtual:X family), "surround_back" (the ES 6.1 modes, Multi Ch In 7.1),
--          "more_than_front" (Dolby Surround)
--   nav:   in the Navigator list (SM1)
-- Citations for the needs: manual "Types of input signals, and corresponding sound modes" (pp. 258-260) and
-- "Sound modes and channel output" (p. 253), as summarized in the research doc section 1.1 and 1.2.

local LISTED = {
	-- SM1 order
	{ "DIRECT", "Direct", nav = true },
	{ "PURE DIRECT", "Pure Direct", nav = true },
	{ "STEREO", "Stereo", nav = true },
	{ "AUTO", "Auto", nav = true },
	{ "DOLBY DIGITAL", "Dolby Digital", nav = true },
	{ "DTS SURROUND", "DTS Surround", nav = true },
	{ "MCH STEREO", "Multi Ch Stereo", nav = true },
	{ "ROCK ARENA", "Rock Arena", nav = true },
	{ "JAZZ CLUB", "Jazz Club", nav = true },
	{ "MONO MOVIE", "Mono Movie", nav = true },
	{ "MATRIX", "Matrix", nav = true },
	{ "VIDEO GAME", "Video Game", nav = true },
	{ "VIRTUAL", "Virtual", nav = true },
	{ "DOLBY AUDIO-DSUR", "Dolby Surround", needs = "more_than_front", nav = true },
	{ "NEURAL:X", "DTS Neural:X", nav = true },
	{ "VIRTUAL:X", "DTS Virtual:X", needs = "no_height", nav = true },
	-- Dolby decoders and decoder plus Dolby Surround (research 1.2)
	{ "DOLBY ATMOS", "Dolby Atmos" },
	{ "DOLBY AUDIO-DD+DSUR", "Dolby Digital + Dolby Surround" },
	{ "DOLBY AUDIO-DD+", "Dolby Digital Plus" },
	{ "DOLBY AUDIO-DD+ +DSUR", "Dolby Digital Plus + Dolby Surround" },
	{ "DOLBY AUDIO-TRUEHD", "Dolby TrueHD" },
	{ "DOLBY AUDIO-TRUEHD+DSUR", "Dolby TrueHD + Dolby Surround" },
	-- DTS
	{ "DTS96/24", "DTS 96/24" },
	{ "DTS ES DSCRT6.1", "DTS-ES Discrete 6.1", needs = "surround_back" },
	{ "DTS ES MTRX6.1", "DTS-ES Matrix 6.1", needs = "surround_back" },
	{ "DTS+DSUR", "DTS + Dolby Surround" },
	{ "DTS+NEURAL:X", "DTS + Neural:X" },
	{ "DTS+VIRTUAL:X", "DTS + Virtual:X", needs = "no_height" },
	{ "DTS HD", "DTS-HD High Resolution" },
	{ "DTS HD MSTR", "DTS-HD Master Audio" },
	{ "DTS EXPRESS", "DTS Express" },
	{ "DTS HD+DSUR", "DTS-HD + Dolby Surround" },
	{ "DTS HD+NEURAL:X", "DTS-HD + Neural:X" },
	{ "DTS HD+VIRTUAL:X", "DTS-HD + Virtual:X", needs = "no_height" },
	{ "DTS:X", "DTS:X" },
	{ "DTS:X MSTR", "DTS:X Master Audio" },
	{ "DTS:X+VIRTUAL:X", "DTS:X + Virtual:X", needs = "no_height" },
	-- multichannel PCM
	{ "MULTI CH IN", "Multi Ch In" },
	{ "MULTI CH IN 7.1", "Multi Ch In 7.1", needs = "surround_back" },
	{ "M CH IN+DSUR", "Multi Ch In + Dolby Surround" },
	{ "M CH IN+NEURAL:X", "Multi Ch In + Neural:X" },
	{ "M CH IN+VIRTUAL:X", "Multi Ch In + Virtual:X", needs = "no_height" },
}

-- SM3: category recalls, by their first ids
local CATEGORIES = {
	{ "MOVIE", "Movie" },
	{ "MUSIC", "Music" },
	{ "GAME", "Game" },
}

M.MODES = {} -- Set Surround Mode (SM2)
M.NAVIGATOR = {} -- the surround_modes capability (SM1)
M.CATEGORIES = {}
M.QUICK_SELECTS = {}
M.RETIRED = {}
local BY_ID, BY_WIRE, ID_ALIAS = {}, {}, {}
local RETIRED_BY_WIRE = {}

for _, e in ipairs(LISTED) do
	local id = LEGACY_ID[e[1]]
	assert(id, "no legacy id for " .. e[1])
	local mode = { kind = "mode", id = id, wire = e[1], name = e[2], needs = e.needs, nav = e.nav or false }
	M.MODES[#M.MODES + 1] = mode
	if mode.nav then
		M.NAVIGATOR[#M.NAVIGATOR + 1] = mode
	end
	BY_ID[id] = mode
	BY_WIRE[mode.wire] = mode
end

for _, e in ipairs(CATEGORIES) do
	local cat = { kind = "category", id = LEGACY_ID[e[1]], wire = e[1], name = e[2] }
	M.CATEGORIES[#M.CATEGORIES + 1] = cat
	BY_ID[cat.id] = cat
end

-- the Quick Selects: Main 1-4, then Zone 2 1-4
for zone = 0, 1 do
	for n = 1, M.QUICK_PER_ZONE do
		local q = {
			kind = "quick",
			id = M.QUICK_FIRST_ID + zone * M.QUICK_PER_ZONE + n - 1,
			zone = zone,
			number = n,
			name = (zone == 1 and "Zone 2 Quick Select " or "Quick Select ") .. n,
			wire = (zone == 1 and "Z2QUICK" or "MSQUICK") .. n,
		}
		M.QUICK_SELECTS[#M.QUICK_SELECTS + 1] = q -- Programming only, not in the Navigator list (#64)
		BY_ID[q.id] = q
	end
end

for _, e in ipairs(LEGACY) do
	local id, wire = e[1], e[2]
	if not BY_ID[id] then
		local target = M.ALIASES[wire] and BY_WIRE[M.ALIASES[wire]]
		if target then
			ID_ALIAS[id] = target -- an S1 or twin spelling: the old id still commands the listed mode
		else
			local r = { kind = "retired", id = id, wire = wire, name = LEGACY_NAMES[wire] or wire }
			M.RETIRED[#M.RETIRED + 1] = r
			BY_ID[id] = r
			RETIRED_BY_WIRE[wire] = r
		end
	end
end

-- The record for an id (a number or numeric text): a mode, a category, a quick select or a retired entry.
-- An old twin id gives the listed mode it stands for. nil for an id that was never used.
function M.by_id(id)
	id = tonumber(id)
	return id and (BY_ID[id] or ID_ALIAS[id]) or nil
end

local function norm(text)
	return (tostring(text):upper():gsub("^%s+", ""):gsub("%s+$", ""))
end

-- The record a Programming list item (or the name an older command stored) stands for: the current name,
-- then the first list's name or wire text. Case is ignored.
function M.by_name(name)
	if type(name) ~= "string" then
		return nil
	end
	local want = norm(name)
	for _, m in ipairs(M.MODES) do
		if norm(m.name) == want then
			return m
		end
	end
	for _, list in ipairs({ M.CATEGORIES, M.QUICK_SELECTS }) do
		for _, r in ipairs(list) do
			if norm(r.name) == want then
				return r
			end
		end
	end
	for _, e in ipairs(LEGACY) do
		if want == e[2] or (LEGACY_NAMES[e[2]] and norm(LEGACY_NAMES[e[2]]) == want) then
			return M.by_id(e[1])
		end
	end
	return nil
end

-- SM7: the listed mode nearest to a name that is in no list: the decoder it starts with. First match wins.
local NEAREST = {
	{ "DOLBY ATMOS", "DOLBY ATMOS" },
	{ "DOLBY HD", "DOLBY AUDIO-TRUEHD" },
	{ "DOLBY AUDIO-TRUEHD", "DOLBY AUDIO-TRUEHD" },
	{ "DOLBY D+ +", "DOLBY AUDIO-DD+" },
	{ "DOLBY AUDIO-DD+ +", "DOLBY AUDIO-DD+" },
	{ "DOLBY D+", "DOLBY DIGITAL" },
	{ "DOLBY AUDIO-DD+", "DOLBY DIGITAL" },
	{ "DOLBY D EX", "DOLBY DIGITAL" },
	{ "DOLBY P", "DOLBY AUDIO-DSUR" }, -- Pro Logic, PLII, PL2X, PL2Z: the Dolby upmixers
	{ "DTS HD", "DTS HD" },
	{ "DTS ES DSCRT", "DTS ES DSCRT6.1" },
	{ "DTS ES 8CH", "DTS ES DSCRT6.1" },
	{ "DTS ES MTRX", "DTS ES MTRX6.1" },
	{ "DTS96", "DTS96/24" },
	{ "DTS", "DTS SURROUND" },
	{ "M CH IN", "MULTI CH IN" },
}

local function nearest(wire)
	for _, rule in ipairs(NEAREST) do
		if wire:sub(1, #rule[1]) == rule[1] then
			return BY_WIRE[rule[2]]
		end
	end
	return nil
end

-- The record the receiver's `MS` report names exactly: a listed mode (by its wire text or an alias) or a
-- retired entry (SM4: its name still maps). nil for anything else.
function M.find(report)
	if type(report) ~= "string" then
		return nil
	end
	local text = norm(report)
	text = TYPOS[text] or text
	local alias = M.ALIASES[text]
	return BY_WIRE[text] or (alias and BY_WIRE[alias]) or RETIRED_BY_WIRE[text]
end

-- The listed mode the report stands for (SM7): its own, or for a retired name the nearest listed entry.
-- nil for a text that is in no list.
function M.resolve(report)
	local r = M.find(report)
	if r and r.kind == "retired" then
		return nearest(r.wire)
	end
	if not r and type(report) == "string" then
		return nearest(norm(report)) -- a spelling in no list: the decoder it starts with (#57 review m1)
	end
	return r
end

-- SM7: the Navigator entry a mode belongs to (#57 review M1). The Navigator only knows the ids of its own
-- list, so a decoder or combination outside it is shown as its upmixer, or else its decoder family.
-- Multichannel PCM with no upmixer is the receiver's own choice: Auto.
local NAV_FAMILY = {
	{ "find", "VIRTUAL:X", "VIRTUAL:X" },
	{ "find", "NEURAL:X", "NEURAL:X" },
	{ "find", "DSUR", "DOLBY AUDIO-DSUR" },
	{ "prefix", "DOLBY", "DOLBY DIGITAL" },
	{ "prefix", "DTS", "DTS SURROUND" },
	{ "prefix", "MULTI CH IN", "AUTO" },
	{ "prefix", "M CH IN", "AUTO" },
}

function M.navigator_entry(mode)
	if not mode or mode.nav then
		return mode
	end
	local wire = mode.wire or ""
	for _, rule in ipairs(NAV_FAMILY) do
		local hit
		if rule[1] == "find" then
			hit = wire:find(rule[2], 1, true) ~= nil
		else
			hit = wire:sub(1, #rule[2]) == rule[2]
		end
		if hit then
			return BY_WIRE[rule[3]]
		end
	end
	return nil
end

-- The upmixer entries whose report carries the stream's decoder in front (research 1.2: "DOLBY AUDIO-DD+DSUR"
-- after choosing Dolby Surround on a Dolby Digital stream). Their echo is any report naming the upmixer.
local UPMIXER_MARK = { ["DOLBY AUDIO-DSUR"] = "DSUR", ["NEURAL:X"] = "NEURAL:X", ["VIRTUAL:X"] = "VIRTUAL:X" }

-- What `session:set` waits for after selecting `mode`: the list of reports, or for an upmixer a test.
function M.echo(mode)
	local list = M.reports(mode)
	local mark = UPMIXER_MARK[mode.wire]
	if not mark then
		return list
	end
	return function(value)
		if type(value) ~= "string" then
			return false
		end
		for _, v in ipairs(list) do
			if v == value then
				return true
			end
		end
		local text = norm(value)
		-- "VIRTUAL:X" must not match the "VIRTUAL" mode, and "DSUR" also covers "DOLBY SURROUND"
		return text:find(mark, 1, true) ~= nil or (mark == "DSUR" and text:find("DOLBY SURROUND", 1, true) ~= nil)
	end
end

-- Every text the receiver may report for `mode`: its wire name first, then its aliases (sorted).
-- Modes whose report is the decoder the receiver picks for the stream, never their own name (INV section 7).
M.PICKS_DECODER = { AUTO = true }

function M.reports(mode)
	local out = {}
	for alias, wire in pairs(M.ALIASES) do
		if wire == mode.wire then
			out[#out + 1] = alias
		end
	end
	table.sort(out)
	table.insert(out, 1, mode.wire)
	return out
end

-- The wire command that selects the record `id` names, or nil (a retired entry or an unknown id).
function M.command(id)
	local r = M.by_id(id)
	if not r or r.kind == "retired" then
		return nil
	end
	if r.kind == "quick" then
		return r.wire
	end
	return "MS" .. r.wire
end

local function xml_escape(s)
	return (s:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"))
end

-- The body of the surround_modes capability: one element per Navigator entry, no separators.
function M.capability()
	local parts = {}
	for _, m in ipairs(M.NAVIGATOR) do
		parts[#parts + 1] = "<surround_mode><id>" .. m.id .. "</id><name>" .. xml_escape(m.name)
			.. "</name></surround_mode>"
	end
	return table.concat(parts)
end

return M
