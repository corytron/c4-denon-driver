-- RealAVR: the surround mode list (D20): ids, names, wire text, aliases, capability XML.
-- Copyright 2026 Cory Fair. Apache-2.0.
--
-- Contract: docs/stage3-design.md section 2.1; docs/design.md D19, D20.
-- Wire names: docs/research/denon-protocol-inventory.md section 7 (the X2700H list "S2", with the older
-- "S1" Dolby names added, because which family this firmware reports is not known).
-- Capability shape: docs-driverworks-fundamentals 26.5_jumpstart/_3-Configuration.md (the only page that
-- shows a surround_modes capability: concatenated <surround_mode><id/><name/></surround_mode> elements);
-- 12_capabilities and the receiver capability pages only name has_*_surround_mode_select.
-- Proxy commands: 21_receiver_proxy_commands _46 SET_SURROUND_MODE (by id), _35 PULSE_SUR_UP (cycle).
--
-- IDS ARE PERMANENT (D19 freezes them): a new mode is appended at the end of the list, never inserted.
-- The ids of the stock driver's modes are kept; every other mode counts up from 30001 in list order.

local M = {}

M.NEXT = "MSRIGHT"
M.PREVIOUS = "MSLEFT"
M.FIRST_NEW_ID = 30001

-- wire text -> {id, Navigator name} for the modes the stock driver also lists
local STOCK = {
	["MATRIX"] = { 21603, "Matrix" },
	["JAZZ CLUB"] = { 21604, "Jazz Club" },
	["ROCK ARENA"] = { 21605, "Rock Arena" },
	["STEREO"] = { 21606, "Stereo" },
	["VIDEO GAME"] = { 21607, "Video Game" },
	["VIRTUAL"] = { 21608, "Virtual" },
	["MONO MOVIE"] = { 21609, "Mono Movie" },
	["DIRECT"] = { 21618, "Direct" },
	["DOLBY DIGITAL"] = { 21619, "Dolby Digital" },
	["DTS SURROUND"] = { 21620, "DTS Surround" },
	["MOVIE"] = { 21630, "Movie" },
	["MUSIC"] = { 21631, "Music" },
	["GAME"] = { 21632, "Game" },
	["AUTO"] = { 21633, "Auto" },
	["PURE DIRECT"] = { 21695, "Pure Direct" },
	["MCH STEREO"] = { 21697, "MCH Stereo" },
}

-- "prefix" plus each suffix, one entry per variant (INV writes "PL2X C/M" for two modes)
local function fan(prefix, suffixes)
	local out = {}
	for _, s in ipairs(suffixes) do
		out[#out + 1] = prefix .. s
	end
	return out
end

local function add(list, more)
	for _, w in ipairs(more) do
		list[#list + 1] = w
	end
end

-- The wire names in Navigator order: genre, direct, stereo family, Dolby, DTS, multi-channel in.
local function wires()
	local w = {}
	add(w, { "MOVIE", "MUSIC", "GAME" })
	add(w, { "DIRECT", "PURE DIRECT" })
	add(w, { "STEREO", "AUTO", "MCH STEREO", "ROCK ARENA", "JAZZ CLUB", "MONO MOVIE", "MATRIX", "VIDEO GAME",
		"VIRTUAL" })
	-- Dolby, S2 names in INV order
	add(w, { "DOLBY DIGITAL", "DOLBY PRO LOGIC" })
	add(w, fan("DOLBY PLII ", { "MV", "MS", "GM" }))
	add(w, fan("DOLBY PL2X ", { "C", "M" }))
	add(w, { "DOLBY PL2Z H", "DOLBY ATMOS", "DOLBY AUDIO-DSUR", "DOLBY AUDIO-DD", "DOLBY D EX" })
	add(w, fan("DOLBY D+PL2X ", { "C", "M" }))
	add(w, { "DOLBY D+PL2Z H", "DOLBY AUDIO-DD+DSUR" })
	add(w, fan("DOLBY D+NEO:X ", { "C", "M", "G" }))
	add(w, { "DOLBY AUDIO-DD+NEURAL:X", "DOLBY AUDIO-DD+", "DOLBY D+ +EX" })
	add(w, fan("DOLBY D+ +PL2X ", { "C", "M" }))
	add(w, { "DOLBY D+ +PL2Z H", "DOLBY AUDIO-DD+ +DSUR" })
	add(w, fan("DOLBY D+ +NEO:X ", { "C", "M", "G" }))
	add(w, { "DOLBY AUDIO-DD+ +NEURAL:X", "DOLBY AUDIO-TRUEHD", "DOLBY HD+EX" })
	add(w, fan("DOLBY HD+PL2X ", { "C", "M" }))
	add(w, { "DOLBY HD+PL2Z H", "DOLBY AUDIO-TRUEHD+DSUR" })
	add(w, fan("DOLBY HD+NEO:X ", { "C", "M", "G" }))
	add(w, { "DOLBY AUDIO-TRUEHD+NEURAL:X" })
	-- Dolby, S1 names (ASSUMED from the X2400H naming: INV §7 names the style, not every mode)
	add(w, { "DOLBY SURROUND", "DOLBY D+DS", "DOLBY D+", "DOLBY D+ +DS", "DOLBY HD", "DOLBY HD+DS" })
	-- DTS
	add(w, { "DTS SURROUND" })
	add(w, fan("DTS NEO:6 ", { "C", "M" }))
	add(w, fan("DTS NEO:X ", { "C", "M", "G" }))
	add(w, { "NEURAL:X", "VIRTUAL:X", "DTS ES DSCRT6.1", "DTS ES MTRX6.1" })
	add(w, fan("DTS+PL2X ", { "C", "M" }))
	add(w, { "DTS+PL2Z H", "DTS+DSUR", "DTS96/24", "DTS96 ES MTRX", "DTS+NEO:6" })
	add(w, fan("DTS+NEO:X ", { "C", "M", "G" }))
	add(w, { "DTS+NEURAL:X", "DTS+VIRTUAL:X", "DTS ES MTRX+NEURAL:X", "DTS ES DSCRT+NEURAL:X",
		"DTS ES 8CH DSCRT", "DTS EXPRESS", "DTS HD", "DTS HD MSTR" })
	add(w, fan("DTS HD+PL2X ", { "C", "M" }))
	add(w, { "DTS HD+PL2Z H", "DTS HD+DSUR", "DTS HD+NEO:6" })
	add(w, fan("DTS HD+NEO:X ", { "C", "M", "G" }))
	add(w, { "DTS HD+NEURAL:X", "DTS HD+VIRTUAL:X", "DTS:X", "DTS:X MSTR", "DTS:X+VIRTUAL:X" })
	-- multi-channel in
	add(w, { "MULTI CH IN", "MULTI CH IN 7.1", "M CH IN+DOLBY EX" })
	add(w, fan("M CH IN+PL2X ", { "C", "M" }))
	add(w, { "M CH IN+PL2Z H", "M CH IN+DSUR" })
	add(w, fan("M CH IN+NEO:X ", { "C", "M", "G" }))
	add(w, { "M CH IN+NEURAL:X", "M CH IN+VIRTUAL:X" })
	return w
end

-- Other texts the receiver reports for a mode in the list (upper case). Nothing else resolves.
-- "7.1IN" is the event-only report of INV §7 for multi-channel input; we show it as the 7.1 mode.
M.ALIASES = {
	["DSD DIRECT"] = "DIRECT",
	["DSD PURE DIRECT"] = "PURE DIRECT",
	["DOLBY AUDIO-DD+ +NERUAL:X"] = "DOLBY AUDIO-DD+ +NEURAL:X", -- the typo of the sheet
	["7.1IN"] = "MULTI CH IN 7.1",
}

M.MODES = {}
local BY_ID, BY_WIRE = {}, {}

do
	local next_id = M.FIRST_NEW_ID
	for _, wire in ipairs(wires()) do
		local id, name
		local stock = STOCK[wire]
		if stock then
			id, name = stock[1], stock[2]
		else
			id, name = next_id, wire
			next_id = next_id + 1
		end
		local mode = { id = id, name = name, wire = wire }
		M.MODES[#M.MODES + 1] = mode
		BY_ID[id] = mode
		BY_WIRE[wire] = mode
	end
end

function M.by_id(id)
	return BY_ID[tonumber(id)]
end

-- The mode the receiver's `MS` report names, or nil.
function M.resolve(report)
	if type(report) ~= "string" then
		return nil
	end
	local text = report:upper():gsub("^%s+", ""):gsub("%s+$", "")
	local mode = BY_WIRE[text]
	if mode then
		return mode
	end
	local alias = M.ALIASES[text]
	return alias and BY_WIRE[alias] or nil
end

-- Every text the receiver may report for `mode`: its wire name first, then its aliases.
-- Modes whose report is the decoder the receiver picks for the stream, never their own name (INV §7).
M.PICKS_DECODER = { MOVIE = true, MUSIC = true, GAME = true, AUTO = true }

function M.reports(mode)
	local out = { mode.wire }
	for alias, wire in pairs(M.ALIASES) do
		if wire == mode.wire then
			out[#out + 1] = alias
		end
	end
	return out
end

-- The wire command that selects mode `id`, or nil for an id that is not in the list.
function M.command(id)
	local mode = BY_ID[tonumber(id)]
	return mode and ("MS" .. mode.wire) or nil
end

local function xml_escape(s)
	return (s:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"))
end

-- The body of the surround_modes capability: one element per mode, no separators.
function M.capability()
	local parts = {}
	for _, m in ipairs(M.MODES) do
		parts[#parts + 1] = "<surround_mode><id>" .. m.id .. "</id><name>" .. xml_escape(m.name)
			.. "</name></surround_mode>"
	end
	return table.concat(parts)
end

return M
