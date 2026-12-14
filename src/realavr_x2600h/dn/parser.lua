-- RealAVR: receiver frames to events (framing and line parser). Copyright 2026 Cory Fair. Apache-2.0.
-- Contract: docs/session-design.md section 3. Line formats: docs/research/denon-protocol-inventory.md
-- sections 2 and 4-10. `parse` is pure; `new(deps):feed` keeps the partial line and uses deps.now().

local M = {}

local MAX_LINE = 135
local STALE_MS = 2000

-- Event constructor: every event carries the raw line.
local function ev(raw, kind, zone, key, value)
	return { kind = kind, zone = zone, key = key, value = value, raw = raw }
end

local function other(raw)
	return { kind = "other", key = raw:sub(1, 2), raw = raw }
end

-- "45" -> 45, "455" -> 45.5 (receiver units); nil unless 2 or 3 digits.
local function volume_units(d)
	if d:match("^%d%d$") then
		return tonumber(d)
	elseif d:match("^%d%d%d$") then
		return tonumber(d) / 10
	end
	return nil
end

-- "50" -> 0, "505" -> 0.5 (dB around 50); "00" -> "off" when allow_off.
local function level_db(d, allow_off)
	local n = volume_units(d)
	if n == nil then
		return nil
	end
	if n == 0 and allow_off then
		return "off"
	end
	return n - 50
end

local function parse_power(line)
	local v = line:sub(3)
	if v == "ON" then
		return ev(line, "power", nil, "unit", "on")
	elseif v == "STANDBY" then
		return ev(line, "power", nil, "unit", "standby")
	end
	return other(line)
end

local function onoff(line, kind, zone, v)
	local on = v == "ON"
	if not on and v ~= "OFF" then
		return other(line)
	end
	if kind == "mute" then
		return ev(line, kind, zone, nil, on)
	end
	return ev(line, kind, zone, nil, on and "on" or "off")
end

local function parse_cv(line, rest, zone)
	if rest == "END" then
		return ev(line, "channel_end", zone)
	end
	local ch, d = rest:match("^(%S+)%s+(%d+)$")
	if ch then
		local v = level_db(d, true)
		if v ~= nil then
			return ev(line, "channel", zone, ch, v)
		end
	end
	return other(line)
end

local function parse_main_volume(line)
	local rest = line:sub(3)
	local d = rest:match("^MAX%s*(%d+)$")
	if d then
		local v = volume_units(d)
		if v then
			return ev(line, "volume_max", "main", nil, v)
		end
		return other(line)
	end
	local v = volume_units(rest)
	if v then
		return ev(line, "volume", "main", nil, v)
	end
	return other(line)
end

local function parse_si(line)
	local rest = line:sub(3)
	if rest == "" then
		return other(line)
	end
	return ev(line, "input", "main", nil, rest)
end

local function parse_ms(line)
	local rest = line:sub(3)
	local q = rest:match("^QUICK(%d)$")
	if q then
		return ev(line, "quick", "main", nil, tonumber(q))
	end
	if rest == "" or rest:match("^QUICK") then
		return other(line)
	end
	return ev(line, "surround", "main", nil, rest)
end

-- Zone 2 rest words that are not an input name.
local Z2_NOT_INPUT = { "PS", "CS", "HPF", "HDA", "UP", "DOWN" }

local function parse_z2(line)
	local rest = line:sub(3)
	if rest == "ON" or rest == "OFF" then
		return onoff(line, "power", "zone2", rest)
	end
	local vol = rest:match("^%d%d%d?$") and volume_units(rest)
	if vol then
		return ev(line, "volume", "zone2", nil, vol)
	end
	if rest:sub(1, 2) == "MU" then
		return onoff(line, "mute", "zone2", rest:sub(3))
	end
	local q = rest:match("^QUICK(%d)$")
	if q then
		return ev(line, "quick", "zone2", nil, tonumber(q))
	end
	if rest:sub(1, 5) == "QUICK" then
		return other(line)
	end
	local slp = rest:match("^SLP(.+)$")
	if slp then
		local v = slp == "OFF" and "OFF" or (slp:match("^%d+$") and tonumber(slp))
		if v then
			return ev(line, "setting", "zone2", "SLP", v)
		end
		return other(line)
	end
	local stby = rest:match("^STBY(.+)$")
	if stby then
		return ev(line, "setting", "zone2", "STBY", stby)
	end
	if rest:sub(1, 2) == "CV" then
		return parse_cv(line, rest:sub(3), "zone2")
	end
	if rest == "" then
		return other(line)
	end
	for _, p in ipairs(Z2_NOT_INPUT) do
		if rest:sub(1, #p) == p then
			return other(line)
		end
	end
	return ev(line, "input", "zone2", nil, rest)
end

-- PS families. Order matters where one key starts another (DELAY before DEL).
local PS_NUMERIC = {
	{ "DELAY", "num" }, { "DEL", "num" }, { "BAS", "db" }, { "TRE", "db" }, { "SWL", "dboff" }, { "CLV", "dboff" },
	{ "DIC", "num" }, { "LFE", "num" }, { "REFLEV", "num" },
}
local PS_TEXT = {
	"TONE CTRL", "DYNEQ", "MULTEQ", "DYNVOL", "LOM", "CINEMA EQ", "DRC", "RSTR", "NEURAL", "GEQ", "HEQ",
	"RSZ", "SPV", "CES", "FRONT", "SWR",
}

local function strip_sep(s)
	return (s:gsub("^[%s:%.]+", ""))
end

local function parse_ps(line)
	local rest = line:sub(3)
	for _, row in ipairs(PS_NUMERIC) do
		local key, mode = row[1], row[2]
		if rest:sub(1, #key) == key then
			local v = strip_sep(rest:sub(#key + 1))
			if v:match("^%d+$") then
				local val
				if mode == "num" then
					val = tonumber(v)
				else
					val = level_db(v, mode == "dboff")
				end
				if val ~= nil then
					return ev(line, "setting", nil, key, val)
				end
			elseif v == "ON" or v == "OFF" then
				return ev(line, "setting", nil, key, v)
			end
			return other(line)
		end
	end
	for _, key in ipairs(PS_TEXT) do
		if rest:sub(1, #key) == key then
			local v = strip_sep(rest:sub(#key + 1))
			if v ~= "" then
				return ev(line, "setting", nil, key, v)
			end
			return other(line)
		end
	end
	return other(line)
end

local VS_KEYS = { "VSSCH", "VSSC", "VSMONI", "VSAUDIO", "VSVPM", "VSASP" }

local function parse_vs(line)
	for _, key in ipairs(VS_KEYS) do
		if line:sub(1, #key) == key then
			local v = strip_sep(line:sub(#key + 1))
			if v ~= "" then
				return ev(line, "setting", nil, key, v)
			end
			return other(line)
		end
	end
	return other(line)
end

-- Simple "<KEY><value>" settings: SV, SD, DC, PV, ECO, STBY, DIM, BTTX, MNZST.
local function keyed(line, key)
	local v = strip_sep(line:sub(#key + 1))
	if v == "" then
		return other(line)
	end
	return ev(line, "setting", nil, key, v)
end

-- FU10 (#23 m1): PV and SD also report things that are not a mode (PVCN 050, PVBR, PVENH...; SDARC, SDEARC). Only a
-- mode word becomes the setting, so Picture Mode and Audio Input Mode keep their last mode (inventory sections 8, 9).
local PV_MODES = { OFF = true, STD = true, MOV = true, VVD = true, STM = true, CTM = true, DAY = true, NGT = true }
local SD_MODES = { AUTO = true, HDMI = true, DIGITAL = true, ANALOG = true, ["7.1IN"] = true, NO = true }

local function keyed_mode(line, key, modes)
	local v = strip_sep(line:sub(#key + 1))
	if modes[v] then
		return ev(line, "setting", nil, key, v)
	end
	return other(line)
end

local function parse_slp(line)
	local rest = line:sub(4)
	if rest == "OFF" then
		return ev(line, "setting", nil, "SLP", "OFF")
	elseif rest:match("^%d+$") then
		return ev(line, "setting", nil, "SLP", tonumber(rest))
	end
	return other(line)
end

local function parse_tuner(line)
	local p = line:sub(1, 2)
	local rest = line:sub(5)
	if line:sub(3, 4) ~= "AN" then
		return other(line)
	end
	if p == "TF" then
		if rest:match("^%d%d%d%d%d%d$") then
			-- stage3-design 3.1: `nnnn.nn` with the point removed. AM (kHz) from 053000 up,
			-- FM (MHz) up to 010800: AM 101000 = 1010 kHz, FM 010570 = 105.70 MHz.
			local n = tonumber(rest)
			local e
			if n >= 50000 then
				e = ev(line, "tuner", nil, "freq", math.floor(n / 100))
				e.band = "AM"
			else
				e = ev(line, "tuner", nil, "freq", n)
				e.band = "FM"
			end
			return e
		end
	elseif p == "TP" then
		if rest == "OFF" then
			return ev(line, "tuner", nil, "preset", "off")
		elseif rest:match("^%d+$") then
			return ev(line, "tuner", nil, "preset", tonumber(rest))
		end
	elseif p == "TM" then
		if rest == "AUTO" or rest == "MANUAL" then
			return ev(line, "tuner", nil, "mode", rest)
		elseif rest == "AM" or rest == "FM" or rest == "DAB" then
			return ev(line, "tuner", nil, "band", rest)
		end
	end
	return other(line)
end

local function parse_mn(line)
	if line:sub(1, 5) == "MNZST" then
		return keyed(line, "MNZST")
	end
	local v = line:match("^MNMEN%s*(%u+)$")
	if v == "ON" then
		return ev(line, "menu", nil, nil, true)
	elseif v == "OFF" then
		return ev(line, "menu", nil, nil, false)
	end
	return other(line)
end

local function starts(line, s)
	return line:sub(1, #s) == s
end

-- VIALL2? (stage3b-design 2): model, serial and firmware lines. The serial is data, never logged here.
local function parse_vi(line)
	if not starts(line, "VIALL2") then
		return other(line)
	end
	local rest = line:sub(7)
	if rest == "" then
		return other(line)
	end
	if starts(rest, "S/N.") then
		local serial = rest:sub(5)
		if serial == "" then
			return other(line)
		end
		return { kind = "info", key = "serial", value = serial, raw = line }
	end
	local name, version = rest:match("^([%w]+):(.*)$")
	if name then
		return { kind = "info", key = "fw_" .. name, value = version, raw = line }
	end
	if rest:find(":", 1, true) then
		return other(line)
	end
	return { kind = "info", key = "model", value = rest, raw = line }
end

-- Dispatch on the first two characters; anything unhandled is "other".
local HANDLERS = {
	VI = parse_vi,
	PW = parse_power,
	ZM = function(line)
		return onoff(line, "power", "main", line:sub(3))
	end,
	Z2 = parse_z2,
	MV = parse_main_volume,
	MU = function(line)
		return onoff(line, "mute", "main", line:sub(3))
	end,
	MS = parse_ms,
	SI = parse_si,
	SV = function(line)
		return keyed(line, "SV")
	end,
	SD = function(line)
		return keyed_mode(line, "SD", SD_MODES)
	end,
	DC = function(line)
		return keyed(line, "DC")
	end,
	PV = function(line)
		return keyed_mode(line, "PV", PV_MODES)
	end,
	CV = function(line)
		return parse_cv(line, line:sub(3), nil)
	end,
	PS = parse_ps,
	VS = parse_vs,
	TF = parse_tuner,
	TP = parse_tuner,
	TM = parse_tuner,
	MN = parse_mn,
	BT = function(line)
		return starts(line, "BTTX") and keyed(line, "BTTX") or other(line)
	end,
	EC = function(line)
		return starts(line, "ECO") and keyed(line, "ECO") or other(line)
	end,
	DI = function(line)
		return starts(line, "DIM") and keyed(line, "DIM") or other(line)
	end,
	ST = function(line)
		return starts(line, "STBY") and keyed(line, "STBY") or other(line)
	end,
	SL = function(line)
		return starts(line, "SLP") and parse_slp(line) or other(line)
	end,
}

-- Pure: one line (no CR) to one event table. Never raises.
function M.parse(line)
	if type(line) ~= "string" then
		line = tostring(line)
	end
	local h = HANDLERS[line:sub(1, 2)]
	if not h then
		return other(line)
	end
	local ok, res = pcall(h, line)
	if ok and type(res) == "table" then
		return res
	end
	return other(line)
end

local Parser = {}
Parser.__index = Parser

-- deps.now() -> milliseconds. Only :feed uses it.
function M.new(deps)
	return setmetatable({
		now = deps and deps.now or function()
			return 0
		end,
		buf = "",
		buf_since = 0,
		skipping = false, -- inside an over-long line: discard until its CR
		skip_since = 0,
		drops = 0,
	}, Parser)
end

function Parser:dropped()
	return self.drops
end

-- Returns an array of complete lines (CR removed). Over-long lines and partial lines older than 2 s are dropped.
function Parser:feed(chunk)
	local lines = {}
	local t = self.now()
	if self.buf ~= "" and t - self.buf_since > STALE_MS then
		self.drops = self.drops + 1
		self.buf = ""
	end
	if self.skipping and t - self.skip_since > STALE_MS then
		self.skipping = false -- the end of the long line was lost: do not eat the next good line
	end
	local data = self.buf .. (chunk or "")
	local started = self.buf == "" and t or self.buf_since
	local pos = 1
	while true do
		local cr = data:find("\r", pos, true)
		if not cr then
			break
		end
		local seg = data:sub(pos, cr - 1):gsub("^\n+", ""):gsub("\n+$", "")
		pos = cr + 1
		if self.skipping then
			self.skipping = false -- the dropped line ends here
		elseif #seg > MAX_LINE then
			self.drops = self.drops + 1
		elseif seg ~= "" then
			lines[#lines + 1] = seg
		end
		started = t
	end
	local rest = data:sub(pos)
	if self.skipping then
		rest = ""
	elseif #rest > MAX_LINE then
		self.drops = self.drops + 1
		self.skipping = true
		rest = ""
	end
	self.buf = rest
	if rest ~= "" then
		self.buf_since = started
	end
	if self.skipping then
		self.skip_since = t
	end
	return lines
end

return M
