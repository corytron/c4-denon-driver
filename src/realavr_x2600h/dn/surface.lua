-- RealAVR: the Programming surface as data (commands, variables, events, conditionals).
-- Copyright 2026 Cory Fair. Apache-2.0.
--
-- Contract: docs/stage3-design.md section 4 (D7, D19). Pure data and small formatters: no deps, no C4.
-- `dn.programming` runs it, `tools/gen_surface.lua` writes it into driver.xml. Every name, parameter name,
-- list item and event id below is frozen at 1.0 (D19): add to the end, never reorder or rename.
--
-- Command shapes (SDK: docs-driverworks-fundamentals 9_commands/_1-COMMANDS.md, parameter types LIST,
-- RANGED_INTEGER, RANGED_FLOAT; docs-driverworks-xml 35_commands_xml):
--   { name, params = { {name, type, items | min, max, step} }, run = <how> }
--   run.wire(p) -> string | {strings} (nil = refuse), run.key (string | fn), run.kind,
--       run.path + run.expected (string | fn): sent with session:set and its echo; no path: session:send;
--   run.target ("avproxy" | "sound" | "tuner" | "osd") with run.command(p), run.params(p),
--   or run.half(p) -> zone, half.
-- Variables (SDK: docs-driverworks-api 36_variable/_1-AddVariable.md): value strings, "1"/"0" for BOOL.
--   { name, label, type, paths, fmt(get) -> string | nil, items?, true_text?, false_text?, current?, event }
-- Events (docs-driverworks-xml 40_events_xml): one per variable, id = the variable's index.
-- Conditionals (docs-driverworks-fundamentals 10_conditionals): BOOL per BOOL variable, LIST per list variable.

local inputs = require("dn.inputs")
local volume = require("dn.volume")

local M = {}

M.COMMANDS = {}
M.VARIABLES = {}
M.EVENTS = {}
M.CONDITIONALS = {}

-- ---------------------------------------------------------------------
-- lazy list sources

-- dn.surround is built by another agent: a missing module fails when its list is first needed.
function M.surround()
	local ok, mod = pcall(require, "dn.surround")
	if not ok then
		error("dn.surround is not available (stage3-design 2.1): " .. tostring(mod), 0)
	end
	return mod
end

-- The names Set Surround Mode offers and the conditional asks by (SM2): the modes of dn.surround's MODES list.
local function surround_names()
	local names = {}
	for _, mode in ipairs(M.surround().MODES) do
		names[#names + 1] = mode.name
	end
	return names
end

-- The item list of a parameter or a conditional (a table, or a function for a lazy one).
function M.items(def)
	local it = def.items
	if type(it) == "function" then
		return it()
	end
	return it
end

-- ---------------------------------------------------------------------
-- helpers

local function round(x)
	return math.floor(x + 0.5)
end

-- value strings: no "-0", no trailing ".0" (Lua 5.1 prints whole numbers without it)
local function num(n)
	if n == 0 then
		return "0"
	end
	return tostring(n)
end

-- label <-> wire pairs, in list order
local function enum(rows)
	local e = { rows = rows, items = {}, wire = {}, label = {} }
	for _, r in ipairs(rows) do
		e.items[#e.items + 1] = r[1]
		e.wire[r[1]] = r[2]
		e.label[r[2]] = r[1]
	end
	return e
end

local ONOFF = enum({ { "On", "ON" }, { "Off", "OFF" } })

local function list(name, items)
	return { name = name, type = "LIST", items = items }
end

local function ranged_int(name, min, max)
	return { name = name, type = "RANGED_INTEGER", min = min, max = max }
end

local function ranged_float(name, min, max, step)
	return { name = name, type = "RANGED_FLOAT", min = min, max = max, step = step }
end

local function zone_param()
	return list("Zone", { "Main", "Zone 2" })
end

local function zone_of(p)
	return p.Zone == "Zone 2" and 1 or 0
end

local function add_command(name, params, run, description)
	if not description then
		local words = {}
		for i = 1, #params do
			words[i] = "PARAM" .. i
		end
		description = #words > 0 and (name .. ": " .. table.concat(words, ", ")) or name
	end
	M.COMMANDS[#M.COMMANDS + 1] = {
		name = name, params = params, run = run, description = description, sort_order = #M.COMMANDS,
	}
end

-- A command that sets one PS/VS/... family value: wire = prefix .. the enum's wire word.
local function enum_setting(name, pname, e, prefix, key, path)
	add_command(name, { list(pname, e.items) }, {
		wire = function(p)
			return prefix .. e.wire[p[pname]]
		end,
		key = key,
		path = path,
		expected = function(p)
			return e.wire[p[pname]]
		end,
	})
end

-- ---------------------------------------------------------------------
-- enumerations shared by a command's list and its variable's text

local SLEEP_ITEMS = { "Off" }
for m = 10, 120, 10 do
	SLEEP_ITEMS[#SLEEP_ITEMS + 1] = tostring(m)
end

local STBY_MAIN = enum({ { "Off", "OFF" }, { "15 min", "15M" }, { "30 min", "30M" }, { "60 min", "60M" } })
local STBY_Z2 = enum({ { "Off", "OFF" }, { "2 h", "2H" }, { "4 h", "4H" }, { "8 h", "8H" } })
local STBY_ITEMS = { "Off", "15 min", "30 min", "60 min", "2 h", "4 h", "8 h" }

local ECO = enum({ { "On", "ON" }, { "Auto", "AUTO" }, { "Off", "OFF" } })
local DIMMER = enum({ { "Bright", "BRI" }, { "Dim", "DIM" }, { "Dark", "DAR" }, { "Off", "OFF" } })
local MULTEQ = enum({
	{ "Reference", "AUDYSSEY" }, { "L/R Bypass", "BYP.LR" }, { "Flat", "FLAT" }, { "Off", "OFF" },
})
local DYNVOL = enum({ { "Off", "OFF" }, { "Light", "LIT" }, { "Medium", "MED" }, { "Heavy", "HEV" } })
local DRC = enum({ { "Auto", "AUTO" }, { "Low", "LOW" }, { "Medium", "MID" }, { "High", "HI" }, { "Off", "OFF" } })
local RESTORER = enum({ { "Off", "OFF" }, { "Low", "LOW" }, { "Medium", "MED" }, { "High", "HI" } })
local ROOM = enum({
	{ "Small", "S" }, { "Medium-Small", "MS" }, { "Medium", "M" }, { "Medium-Large", "ML" }, { "Large", "L" },
})
local FRONT = enum({ { "A", "SPA" }, { "B", "SPB" }, { "A+B", "A+B" } })
local BLUETOOTH = enum({ { "Off", "OFF" }, { "Bluetooth + Speakers", "SP" }, { "Bluetooth Only", "BT" } })
local HDMI_OUT = enum({ { "Auto", "AUTO" }, { "Monitor 1", "1" }, { "Monitor 2", "2" } })
local HDMI_AUDIO = enum({ { "AVR", "AMP" }, { "TV", "TV" } })
local VPM = enum({ { "Auto", "AUTO" }, { "Game", "GAME" }, { "Movie", "MOVI" }, { "Bypass", "BYP" } })
local PICTURE = enum({
	{ "Off", "OFF" }, { "Standard", "STD" }, { "Movie", "MOV" }, { "Vivid", "VVD" }, { "Streaming", "STM" },
	{ "ISF Day", "DAY" }, { "ISF Night", "NGT" }, { "Custom", "CTM" },
})
local AUDIO_IN = enum({ { "Auto", "AUTO" }, { "HDMI", "HDMI" }, { "Digital", "DIGITAL" }, { "Analog", "ANALOG" } })
local REFLEV = enum({ { "0", "0" }, { "5", "5" }, { "10", "10" }, { "15", "15" } })

-- Video Select: Off, On, then every source that has a video path (stage2-design 1).
local video_rows = { { "Off", "OFF" }, { "On", "ON" } }
for _, s in ipairs(inputs.SOURCES) do
	if s.video then
		video_rows[#video_rows + 1] = { s.name, s.code }
	end
end
local VIDEO_SELECT = enum(video_rows)

local CHANNELS = {
	"FL", "FR", "C", "SW", "SL", "SR", "SB", "SBL", "SBR", "FHL", "FHR", "TFL", "TFR", "TML", "TMR", "FDL", "FDR",
	"SDL", "SDR",
}

-- ---------------------------------------------------------------------
-- commands (table order is the order in Composer)

-- Power
add_command("Zone Power", { zone_param(), list("State", { "On", "Off" }) }, {
	target = "avproxy",
	command = function(p)
		return p.State == "On" and "CONNECT_OUTPUT" or "DISCONNECT_OUTPUT"
	end,
	params = function(p)
		return { OUTPUT = zone_of(p) == 1 and 4001 or 4000 }
	end,
})

add_command("Receiver Standby", {}, { wire = function()
	return "PWSTANDBY"
end, key = "PW", kind = "power" })

add_command("Sleep Timer", { zone_param(), list("Minutes", SLEEP_ITEMS) }, {
	wire = function(p)
		local pre = zone_of(p) == 1 and "Z2SLP" or "SLP"
		if p.Minutes == "Off" then
			return pre .. "OFF"
		end
		return string.format("%s%03d", pre, tonumber(p.Minutes))
	end,
	key = function(p)
		return zone_of(p) == 1 and "Z2SLP" or "SLP"
	end,
	path = function(p)
		return zone_of(p) == 1 and "settings.Z2SLP" or "settings.SLP"
	end,
	expected = function(p)
		if p.Minutes == "Off" then
			return "OFF"
		end
		return tonumber(p.Minutes)
	end,
})

add_command("Auto Standby", { zone_param(), list("Time", STBY_ITEMS) }, {
	wire = function(p)
		local e = zone_of(p) == 1 and STBY_Z2 or STBY_MAIN
		local w = e.wire[p.Time]
		if not w then
			return nil, "not a choice for this zone"
		end
		return (zone_of(p) == 1 and "Z2STBY" or "STBY") .. w
	end,
	key = function(p)
		return zone_of(p) == 1 and "Z2STBY" or "STBY"
	end,
	path = function(p)
		return zone_of(p) == 1 and "settings.Z2STBY" or "settings.STBY"
	end,
	expected = function(p)
		return (zone_of(p) == 1 and STBY_Z2 or STBY_MAIN).wire[p.Time]
	end,
})

enum_setting("ECO Mode", "Mode", ECO, "ECO", "ECO", "settings.ECO")

-- Display
enum_setting("Dimmer", "Brightness", DIMMER, "DIM ", "DIM", "settings.DIM")

-- Locks (INV section 4): the receiver does not report them, so no echo.
local PANEL_LOCK = enum({
	{ "Off", "SYPANEL LOCK OFF" }, { "On", "SYPANEL LOCK ON" }, { "On + Volume", "SYPANEL+V LOCK ON" },
})
add_command("Panel Lock", { list("State", PANEL_LOCK.items) }, {
	wire = function(p)
		return PANEL_LOCK.wire[p.State]
	end,
	key = "SYPANEL",
})

add_command("Remote Lock", { list("State", { "On", "Off" }) }, {
	wire = function(p)
		return "SYREMOTE LOCK " .. (p.State == "On" and "ON" or "OFF")
	end,
	key = "SYREMOTE",
})

-- Volume
add_command("Set Volume (dB)", { zone_param(), ranged_float("dB", -80, 18, 0.5) }, {
	target = "avproxy",
	half = function(p)
		local z = zone_of(p)
		local db = p.dB
		if z == 1 then
			db = round(db) -- Zone 2 takes whole dB only
		end
		return z, round((db + 80) * 2)
	end,
})

add_command("Mute", { zone_param(), list("State", { "On", "Off", "Toggle" }) }, {
	target = "avproxy",
	command = function(p)
		return ({ On = "MUTE_ON", Off = "MUTE_OFF", Toggle = "MUTE_TOGGLE" })[p.State]
	end,
	params = function(p)
		return { OUTPUT = zone_of(p) == 1 and 4001 or 4000 }
	end,
})

-- Quick Select (the receiver declares 4 per zone, probe-2026-12-08)
add_command("Quick Select Recall", { zone_param(), ranged_int("Number", 1, 4) }, {
	wire = function(p)
		return string.format("%sQUICK%d", zone_of(p) == 1 and "Z2" or "MS", p.Number)
	end,
	key = function(p)
		return zone_of(p) == 1 and "Z2QUICK" or "MSQUICK"
	end,
	path = function(p)
		return zone_of(p) == 1 and "zone2.quick" or "main.quick"
	end,
	expected = function(p)
		return p.Number
	end,
})

add_command("Quick Select Store", { zone_param(), ranged_int("Number", 1, 4), list("Confirm", { "Overwrite" }) }, {
	wire = function(p)
		if p.Confirm ~= "Overwrite" then
			return nil, "not confirmed"
		end
		return string.format("%sQUICK%d MEMORY", zone_of(p) == 1 and "Z2" or "MS", p.Number)
	end,
	key = function(p)
		return zone_of(p) == 1 and "Z2QUICKMEM" or "MSQUICKMEM"
	end,
})

-- Surround
add_command("Set Surround Mode", { list("Mode", surround_names) }, {
	target = "sound",
	command = function()
		return "SET_SURROUND_MODE"
	end,
	params = function(p)
		-- by_name also finds the names an older command stored (a retired mode, Movie, Music, Game): dn.sound
		-- then refuses it or recalls the category (SM3, SM4)
		local rec = M.surround().by_name(p.Mode)
		if rec then
			return { SURROUND_MODE = rec.id }
		end
		return nil
	end,
})

add_command("Next Surround Mode", {}, { wire = function()
	return "MSRIGHT"
end, key = "MS" })

add_command("Previous Surround Mode", {}, { wire = function()
	return "MSLEFT"
end, key = "MS" })

-- Tone. Bass and Treble go through dn.sound, so the tone-control step of Navigator's slider applies.
enum_setting("Tone Control", "State", ONOFF, "PSTONE CTRL ", "TONE", "settings.TONE CTRL")

add_command("Bass", { ranged_int("dB", -6, 6) }, {
	target = "sound",
	command = function()
		return "SET_BASS_LEVEL"
	end,
	params = function(p)
		return { LEVEL = 50 + p.dB }
	end,
})

add_command("Treble", { ranged_int("dB", -6, 6) }, {
	target = "sound",
	command = function()
		return "SET_TREBLE_LEVEL"
	end,
	params = function(p)
		return { LEVEL = 50 + p.dB }
	end,
})

-- Levels (INV section 8): 50 = 0 dB, 38-62, a half dB takes a third digit.
local function level_text(db)
	return volume.text(round((db + 50) * 2))
end

add_command("Channel Level", { list("Channel", CHANNELS), ranged_float("dB", -12, 12, 0.5) }, {
	wire = function(p)
		return "CV" .. p.Channel .. " " .. level_text(p.dB)
	end,
	key = function(p)
		return "CV" .. p.Channel
	end,
	path = function(p)
		return "channels.main." .. p.Channel
	end,
	expected = function(p)
		return p.dB
	end,
})

add_command("Reset Channel Levels", {}, { wire = function()
	return "CVZRL"
end, key = "CVZRL" })

add_command("Subwoofer Level", { ranged_float("dB", -12, 12, 0.5) }, {
	wire = function(p)
		return "PSSWL " .. level_text(p.dB)
	end,
	key = "SWL",
	path = "settings.SWL",
	expected = function(p)
		return p.dB
	end,
})

add_command("Center Level", { ranged_float("dB", -12, 12, 0.5) }, {
	wire = function(p)
		return "PSCLV " .. level_text(p.dB)
	end,
	key = "CLV",
	path = "settings.CLV",
	expected = function(p)
		return p.dB
	end,
})

add_command("Dialog Control", { ranged_int("Level", 0, 6) }, {
	wire = function(p)
		return string.format("PSDIC %02d", p.Level)
	end,
	key = "DIC",
	path = "settings.DIC",
	expected = function(p)
		return p.Level
	end,
})

add_command("LFE Level", { ranged_int("dB", -10, 0) }, {
	wire = function(p)
		return string.format("PSLFE %02d", 0 - p.dB)
	end,
	key = "LFE",
	path = "settings.LFE",
	expected = function(p)
		return 0 - p.dB
	end,
})

-- Audyssey
enum_setting("MultEQ", "Mode", MULTEQ, "PSMULTEQ:", "MULTEQ", "settings.MULTEQ")
enum_setting("Dynamic EQ", "State", ONOFF, "PSDYNEQ ", "DYNEQ", "settings.DYNEQ")

add_command("Reference Level Offset", { list("dB", REFLEV.items) }, {
	wire = function(p)
		return "PSREFLEV " .. p.dB
	end,
	key = "REFLEV",
	path = "settings.REFLEV",
	expected = function(p)
		return tonumber(p.dB)
	end,
})

enum_setting("Dynamic Volume", "Mode", DYNVOL, "PSDYNVOL ", "DYNVOL", "settings.DYNVOL")

-- Processing
enum_setting("Loudness Management", "State", ONOFF, "PSLOM ", "LOM", "settings.LOM")
enum_setting("Cinema EQ", "State", ONOFF, "PSCINEMA EQ.", "CINEMA", "settings.CINEMA EQ")
enum_setting("Neural:X", "State", ONOFF, "PSNEURAL ", "NEURAL", "settings.NEURAL")
enum_setting("Graphic EQ", "State", ONOFF, "PSGEQ ", "GEQ", "settings.GEQ")
enum_setting("Headphone EQ", "State", ONOFF, "PSHEQ ", "HEQ", "settings.HEQ")
enum_setting("Speaker Virtualizer", "State", ONOFF, "PSSPV ", "SPV", "settings.SPV")
enum_setting("Center Spread", "State", ONOFF, "PSCES ", "CES", "settings.CES")
enum_setting("Dynamic Compression", "Mode", DRC, "PSDRC ", "DRC", "settings.DRC")
enum_setting("Restorer", "Mode", RESTORER, "PSRSTR ", "RSTR", "settings.RSTR")

add_command("Audio Delay", { ranged_int("ms", 0, 500) }, {
	wire = function(p)
		return string.format("PSDELAY %03d", p.ms)
	end,
	key = "DELAY",
	path = "settings.DELAY",
	expected = function(p)
		return p.ms
	end,
})

enum_setting("Room Size", "Size", ROOM, "PSRSZ ", "RSZ", "settings.RSZ")

-- Speakers
enum_setting("Front Speakers", "Speakers", FRONT, "PSFRONT ", "FRONT", "settings.FRONT")

-- Bluetooth Transmitter: on first, then the route (INV section 8). The echo wording is not documented,
-- so nothing waits for it.
add_command("Bluetooth Transmitter", { list("Mode", BLUETOOTH.items) }, {
	wire = function(p)
		local w = BLUETOOTH.wire[p.Mode]
		if w == "OFF" then
			return "BTTX OFF"
		end
		return { "BTTX ON", "BTTX " .. w }
	end,
	key = "BTTX",
})

-- Video
enum_setting("HDMI Output", "Output", HDMI_OUT, "VSMONI", "VSMONI", "settings.VSMONI")
enum_setting("HDMI Audio Out", "Output", HDMI_AUDIO, "VSAUDIO ", "VSAUDIO", "settings.VSAUDIO")
enum_setting("Video Processing", "Mode", VPM, "VSVPM", "VSVPM", "settings.VSVPM")
enum_setting("Picture Mode", "Mode", PICTURE, "PV", "PV", "settings.PV")
enum_setting("Video Select", "Source", VIDEO_SELECT, "SV", "SV", "settings.SV")
enum_setting("Audio Input Mode", "Mode", AUDIO_IN, "SD", "SD", "settings.SD")

-- Zones
enum_setting("All Zone Stereo", "State", ONOFF, "MNZST ", "MNZST", "settings.MNZST")

-- INV section 4: reported as the input of Zone 2; its echo wording is not documented.
add_command("Zone 2 Follows Main", {}, { wire = function()
	return "Z2SOURCE"
end, key = "Z2SI" })

-- Tuner
add_command("Tuner Band", { list("Band", { "AM", "FM" }) }, {
	target = "tuner",
	command = function()
		return "SET_INPUT"
	end,
	params = function(p)
		return { INPUT = p.Band == "AM" and 3020 or 3021 }
	end,
})

add_command("Tuner Preset", { ranged_int("Preset", 1, 56) }, {
	wire = function(p)
		return string.format("TPAN%02d", p.Preset)
	end,
	key = "TPAN",
	path = "tuner.preset",
	expected = function(p)
		return p.Preset
	end,
})

add_command("Tuner Preset Store", { ranged_int("Preset", 1, 56), list("Confirm", { "Overwrite" }) }, {
	wire = function(p)
		if p.Confirm ~= "Overwrite" then
			return nil, "not confirmed"
		end
		return string.format("TPANMEM%02d", p.Preset)
	end,
	key = "TPANMEM",
})

-- On-screen displays (#28, docs/osd-design.md OS9): overrides held by dn.osd until the next power-on.
add_command("Set Info OSD", { list("State", { "On", "Off", "Follow Property" }) }, {
	target = "osd",
	command = function()
		return "INFO"
	end,
	params = function(p)
		return { STATE = p.State }
	end,
})

add_command("Set Volume OSD", { list("Mode", { "Top", "Bottom", "Off", "Follow Property" }) }, {
	target = "osd",
	command = function()
		return "VOLUME"
	end,
	params = function(p)
		return { MODE = p.Mode }
	end,
})

-- SM3: Movie, Music and Game are category recalls: the receiver goes back to the last mode chosen on that
-- button and reports the mode it picked, never the category, so there is no echo to wait for (D17).
add_command("Recall Sound Category", { list("Category", { "Movie", "Music", "Game" }) }, {
	wire = function(p)
		return "MS" .. p.Category:upper()
	end,
	key = "MS",
})

-- ---------------------------------------------------------------------
-- variables (table order is the order the variables are added, and the event ids)

local INITIAL = { BOOL = "0", NUMBER = "0", FLOAT = "0", STRING = "" }

local function add_variable(name, label, vtype, paths, fmt, extra)
	local v = extra or {}
	v.name, v.label, v.type, v.paths, v.fmt = name, label, vtype, paths, fmt
	v.initial = INITIAL[vtype]
	M.VARIABLES[#M.VARIABLES + 1] = v
	v.event = #M.VARIABLES
	return v
end

local function onoff_fmt(path)
	return function(get)
		local v = get(path)
		if v == "ON" then
			return "1"
		elseif v == "OFF" then
			return "0"
		end
		return nil
	end
end

-- power is "on"/"off" (zone) and mute true/false
local function power_fmt(path)
	return function(get)
		local v = get(path)
		if v == "on" then
			return "1"
		elseif v == "off" then
			return "0"
		end
		return nil
	end
end

local function bool_fmt(path)
	return function(get)
		local v = get(path)
		if v == nil then
			return nil
		end
		return v and "1" or "0"
	end
end

local function enum_fmt(path, e)
	return function(get)
		local v = get(path)
		if v == nil then
			return nil
		end
		return e.label[tostring(v)] or tostring(v)
	end
end

local function num_fmt(path, f)
	return function(get)
		local v = get(path)
		if type(v) ~= "number" then
			return nil
		end
		return num(f and f(v) or v)
	end
end

local function sleep_fmt(path)
	return function(get)
		local v = get(path)
		if v == "OFF" then
			return "0"
		elseif type(v) == "number" then
			return num(v)
		end
		return nil
	end
end

local function bool_var(name, label, path, fmt, true_text, false_text)
	return add_variable(name, label, "BOOL", { path }, fmt, {
		true_text = true_text or "On", false_text = false_text or "Off",
	})
end

local function enum_var(name, label, path, e, items)
	return add_variable(name, label, "STRING", { path }, enum_fmt(path, e), { items = items or e.items })
end

local function db_of_receiver(v)
	return v - 80
end

bool_var("MAIN_ZONE_POWER", "Main Zone Power", "main.power", power_fmt("main.power"))
bool_var("ZONE2_POWER", "Zone 2 Power", "zone2.power", power_fmt("zone2.power"))
add_variable("MAIN_SLEEP_TIMER", "Main Sleep Timer", "NUMBER", { "settings.SLP" }, sleep_fmt("settings.SLP"))
add_variable("ZONE2_SLEEP_TIMER", "Zone 2 Sleep Timer", "NUMBER", { "settings.Z2SLP" }, sleep_fmt("settings.Z2SLP"))
enum_var("MAIN_AUTO_STANDBY", "Main Auto Standby", "settings.STBY", STBY_MAIN)
enum_var("ZONE2_AUTO_STANDBY", "Zone 2 Auto Standby", "settings.Z2STBY", STBY_Z2)
enum_var("ECO_MODE", "ECO Mode", "settings.ECO", ECO)
enum_var("DIMMER", "Dimmer", "settings.DIM", DIMMER)
add_variable("MAIN_VOLUME_DB", "Main Volume dB", "FLOAT", { "main.volume" }, num_fmt("main.volume", db_of_receiver))
add_variable("ZONE2_VOLUME_DB", "Zone 2 Volume dB", "FLOAT", { "zone2.volume" },
	num_fmt("zone2.volume", db_of_receiver))
bool_var("MAIN_MUTE", "Main Mute", "main.mute", bool_fmt("main.mute"))
bool_var("ZONE2_MUTE", "Zone 2 Mute", "zone2.mute", bool_fmt("zone2.mute"))
add_variable("MAIN_QUICK_SELECT", "Main Quick Select", "NUMBER", { "main.quick" }, num_fmt("main.quick"))
add_variable("ZONE2_QUICK_SELECT", "Zone 2 Quick Select", "NUMBER", { "zone2.quick" }, num_fmt("zone2.quick"))

-- The variable holds the receiver's own text; the conditional asks by the list's names (dn.surround.resolve).
add_variable("SURROUND_MODE", "Surround Mode", "STRING", { "main.surround" }, function(get)
	local v = get("main.surround")
	if v == nil then
		return nil
	end
	return tostring(v)
end, {
	items = surround_names,
	current = function(text)
		local mode = M.surround().resolve(text)
		return mode and mode.name or nil
	end,
})

bool_var("TONE_CONTROL", "Tone Control", "settings.TONE CTRL", onoff_fmt("settings.TONE CTRL"))
add_variable("BASS_DB", "Bass dB", "NUMBER", { "settings.BAS" }, num_fmt("settings.BAS"))
add_variable("TREBLE_DB", "Treble dB", "NUMBER", { "settings.TRE" }, num_fmt("settings.TRE"))
add_variable("SUBWOOFER_LEVEL_DB", "Subwoofer Level dB", "FLOAT", { "settings.SWL" }, num_fmt("settings.SWL"))
add_variable("CENTER_LEVEL_DB", "Center Level dB", "FLOAT", { "settings.CLV" }, num_fmt("settings.CLV"))
add_variable("DIALOG_CONTROL", "Dialog Control", "NUMBER", { "settings.DIC" }, num_fmt("settings.DIC"))
add_variable("LFE_LEVEL_DB", "LFE Level dB", "NUMBER", { "settings.LFE" }, num_fmt("settings.LFE", function(v)
	return 0 - v
end))
enum_var("MULTEQ", "MultEQ", "settings.MULTEQ", MULTEQ)
bool_var("DYNAMIC_EQ", "Dynamic EQ", "settings.DYNEQ", onoff_fmt("settings.DYNEQ"))
add_variable("REFERENCE_LEVEL_OFFSET", "Reference Level Offset", "NUMBER", { "settings.REFLEV" },
	num_fmt("settings.REFLEV"), { items = REFLEV.items })
enum_var("DYNAMIC_VOLUME", "Dynamic Volume", "settings.DYNVOL", DYNVOL)
bool_var("LOUDNESS_MANAGEMENT", "Loudness Management", "settings.LOM", onoff_fmt("settings.LOM"))
bool_var("CINEMA_EQ", "Cinema EQ", "settings.CINEMA EQ", onoff_fmt("settings.CINEMA EQ"))
bool_var("NEURAL_X", "Neural:X", "settings.NEURAL", onoff_fmt("settings.NEURAL"))
bool_var("GRAPHIC_EQ", "Graphic EQ", "settings.GEQ", onoff_fmt("settings.GEQ"))
bool_var("HEADPHONE_EQ", "Headphone EQ", "settings.HEQ", onoff_fmt("settings.HEQ"))
bool_var("SPEAKER_VIRTUALIZER", "Speaker Virtualizer", "settings.SPV", onoff_fmt("settings.SPV"))
bool_var("CENTER_SPREAD", "Center Spread", "settings.CES", onoff_fmt("settings.CES"))
enum_var("DYNAMIC_COMPRESSION", "Dynamic Compression", "settings.DRC", DRC)
enum_var("RESTORER", "Restorer", "settings.RSTR", RESTORER)
add_variable("AUDIO_DELAY_MS", "Audio Delay ms", "NUMBER", { "settings.DELAY" }, num_fmt("settings.DELAY"))
enum_var("ROOM_SIZE", "Room Size", "settings.RSZ", ROOM)
enum_var("FRONT_SPEAKERS", "Front Speakers", "settings.FRONT", FRONT)
enum_var("BLUETOOTH_TRANSMITTER", "Bluetooth Transmitter", "settings.BTTX", BLUETOOTH)
enum_var("HDMI_OUTPUT", "HDMI Output", "settings.VSMONI", HDMI_OUT)
enum_var("HDMI_AUDIO_OUT", "HDMI Audio Out", "settings.VSAUDIO", HDMI_AUDIO)
enum_var("VIDEO_PROCESSING", "Video Processing", "settings.VSVPM", VPM)
enum_var("PICTURE_MODE", "Picture Mode", "settings.PV", PICTURE)
enum_var("VIDEO_SELECT", "Video Select", "settings.SV", VIDEO_SELECT)
enum_var("AUDIO_INPUT_MODE", "Audio Input Mode", "settings.SD", AUDIO_IN)
bool_var("ALL_ZONE_STEREO", "All Zone Stereo", "settings.MNZST", onoff_fmt("settings.MNZST"))

-- tuner.freq too: a TFAN line sets the band but reports only that path (stage 3 review M3)
add_variable("TUNER_BAND", "Tuner Band", "STRING", { "tuner.band", "tuner.freq" }, function(get)
	local v = get("tuner.band")
	if v == "AM" or v == "FM" then
		return v
	end
	return nil
end, { items = { "AM", "FM" } })

-- tuner.preset is a number, or "off" after TPANOFF
add_variable("TUNER_PRESET", "Tuner Preset", "NUMBER", { "tuner.preset" }, function(get)
	local v = get("tuner.preset")
	if v == "off" then
		return "0"
	elseif type(v) == "number" then
		return num(v)
	end
	return nil
end)

add_variable("VOLUME_LIMIT_DB", "Volume Limit dB", "FLOAT", { "main.volume_max" },
	num_fmt("main.volume_max", db_of_receiver))

-- Zone 2 exists once the receiver has said anything about its power (stage 3 deviation: see the hand-back).
bool_var("ZONE2_AVAILABLE", "Zone 2 Available", "zone2.power", function(get)
	return get("zone2.power") ~= nil and "1" or nil
end, "Yes", "No")

-- stage3-design 3.1: tuner.freq is 10 kHz units for FM (10570), kHz for AM (1010); tuner.band says which.
add_variable("TUNER_FREQUENCY", "Tuner Frequency", "STRING", { "tuner.freq", "tuner.band" }, function(get)
	local f, band = get("tuner.freq"), get("tuner.band")
	if type(f) ~= "number" then
		return nil
	end
	-- FU10 (#23): between a band line and its frequency line the pair does not match (FM is 8750-10790 in 10 kHz
	-- units, AM 520-1710 kHz): show nothing new until it does.
	if (f >= 5000) ~= (band == "FM") then
		return nil
	end
	if band == "FM" then
		return string.format("FM %.2f", f / 100)
	elseif band == "AM" then
		return string.format("AM %d", f)
	end
	return nil
end)

-- On-screen displays (#28, OS10): what the Web Setup last read.
local function osd_fmt(path)
	return function(get)
		return get(path)
	end
end
add_variable("INFO_OSD", "Info OSD", "STRING", { "osd.info" }, osd_fmt("osd.info"), { items = { "On", "Off" } })
add_variable("VOLUME_OSD", "Volume OSD", "STRING", { "osd.volume" }, osd_fmt("osd.volume"),
	{ items = { "Top", "Bottom", "Off" } })

-- ---------------------------------------------------------------------
-- events and conditionals, derived from the variables

for i, v in ipairs(M.VARIABLES) do
	M.EVENTS[#M.EVENTS + 1] = {
		id = i,
		name = v.label .. " Changed",
		description = "When the NAME " .. v.label .. " changes",
		variable = v.name,
		sort_order = i - 1,
	}
end

for _, v in ipairs(M.VARIABLES) do
	local c
	if v.type == "BOOL" then
		c = {
			type = "BOOL", statement = v.label .. " is", description = "NAME " .. v.label .. " is STRING",
			true_text = v.true_text, false_text = v.false_text,
		}
	elseif v.items then
		c = {
			type = "LIST", statement = v.label, description = "NAME " .. v.label .. " LOGIC STRING", items = v.items,
		}
	end
	if c then
		c.id = #M.CONDITIONALS
		c.name = v.name
		c.variable = v.name
		c.sort_order = #M.CONDITIONALS
		c.current = v.current
		M.CONDITIONALS[#M.CONDITIONALS + 1] = c
	end
end

return M
