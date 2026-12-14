-- RealAVR: a fake Denon AVR-X2600H telnet peer for busted specs.
-- Copyright 2026 Cory Fair. Apache-2.0. Written for this project.
--
-- Models the wire behaviour of docs/research/denon-protocol-inventory.md
-- (INV) sections 2 and 4-10 and the receiver edge cases R1-R43
-- (docs/edge-cases-receiver.md), on a virtual clock (fake_c4.new_clock()).
-- Contract: docs/session-design.md section 6. No real time is ever used.
--
-- The fake runtime (tests/helpers/fake_c4.lua) is the other end of the
-- socket. It calls the peer side of this object: set_peer(), open(),
-- close() and receive(data). The receiver calls back peer.online(),
-- peer.offline() and peer.data(chunk).
--
-- Choices where the contract or the sheets are silent (all ASSUMED):
--   * While the unit is on, every command is accepted whatever the zone
--     power is (a zone that is off does not block sets).
--   * Every set is echoed, even to the same value. A set that is greyed,
--     out of range or unknown is ignored with no answer (R26, R28).
--   * An MS change (and an SI change) reports the old mode, then the new
--     one: two MS lines each time, even when both are equal (INV S2).
--   * PWSTANDBY is reported as PWSTANDBY, ZMOFF, then Z2OFF if Zone 2
--     was on (R3, R4). PWON from standby also turns the main zone on.
--   * In standby with network_control off the TCP link stays open and
--     the receiver is mute (R1).
--   * MVMAX follows every MV? answer; a change of the limit through
--     set_max_volume() is not pushed (INV S2 note).

local M = {}

local Receiver = {}
Receiver.__index = Receiver

-- ---------------------------------------------------------------------
-- number formats (INV S2: two digits whole, three digits half step)

local function fmt_half(v, width)
	local whole = math.floor(v)
	if v == whole then
		return string.format("%0" .. width .. "d", whole)
	end
	return string.format("%0" .. width .. "d5", whole)
end

local function parse_half(str)
	local whole = str:match("^(%d%d)$")
	if whole then
		return tonumber(whole)
	end
	whole = str:match("^(%d%d)5$")
	if whole then
		return tonumber(whole) + 0.5
	end
	return nil
end

local function fmt_level(v)
	if v == 0 then
		return "00"
	end
	return fmt_half(v, 2)
end

local function copy_list(t)
	local out = {}
	for i, v in ipairs(t) do
		out[i] = v
	end
	return out
end

local function contains(list, value)
	for _, v in ipairs(list) do
		if v == value then
			return true
		end
	end
	return false
end

-- ---------------------------------------------------------------------
-- defaults

local DEFAULT_SPEAKERS = { "FL", "FR", "C", "SW", "SL", "SR", "FHL", "FHR" }

-- 13 sources on the main zone (probe-2026-12-08 capability list).
local DEFAULT_INPUTS = {
	"PHONO", "CD", "DVD", "BD", "TV", "SAT/CBL", "MPLAY", "GAME",
	"AUX1", "AUX2", "TUNER", "NET", "BT",
}

-- 14 on Zone 2: the same plus SOURCE ("follow main", INV S4).
local DEFAULT_ZONE2_INPUTS = {
	"SOURCE", "PHONO", "CD", "DVD", "BD", "TV", "SAT/CBL", "MPLAY", "GAME",
	"AUX1", "AUX2", "TUNER", "NET", "BT",
}

-- INV S7 (a subset: enough names for every group).
local DEFAULT_MODES = {
	"MOVIE", "MUSIC", "GAME", "DIRECT", "PURE DIRECT", "STEREO", "AUTO",
	"MCH STEREO", "ROCK ARENA", "JAZZ CLUB", "MONO MOVIE", "MATRIX",
	"VIDEO GAME", "VIRTUAL", "DOLBY DIGITAL", "DOLBY PRO LOGIC",
	"DOLBY ATMOS", "DTS SURROUND", "NEURAL:X",
}

-- ---------------------------------------------------------------------
-- settings registry (session-design.md section 3 table, INV S4, S8, S9)
-- kind: "enum" (string values), "num" (numeric, half = half-dB wire
-- format, width = digits), "sleep" ("OFF" or minutes).

local function build_defs(self)
	local defs = {}
	local function add(def)
		defs[#defs + 1] = def
	end
	local function enum(key, prefix, sep, values, default, zone)
		add({ key = key, prefix = prefix, sep = sep, kind = "enum", values = values,
			default = default, zone = zone })
	end
	local function num(key, prefix, lo, hi, default, opts)
		opts = opts or {}
		add({ key = key, prefix = prefix, sep = " ", kind = "num", lo = lo, hi = hi,
			default = default, half = opts.half, width = opts.width or 2,
			step = opts.half and 0.5 or 1, off = opts.off })
	end
	local onoff = { "ON", "OFF" }

	num("BAS", "PSBAS", 44, 56, 50, { half = true })
	num("TRE", "PSTRE", 44, 56, 50, { half = true })
	num("SWL", "PSSWL", 38, 62, 50, { half = true, off = true })
	num("CLV", "PSCLV", 38, 62, 50, { half = true })
	num("LFE", "PSLFE", 0, 10, 0)
	num("DIC", "PSDIC", 0, 6, 3)
	num("DELAY", "PSDELAY", 0, 500, 0, { width = 3 })
	num("DEL", "PSDEL", 0, 300, 0, { width = 3 })
	enum("REFLEV", "PSREFLEV", " ", { "0", "5", "10", "15" }, "0")
	enum("TONE CTRL", "PSTONE CTRL", " ", onoff, "OFF")
	enum("DYNEQ", "PSDYNEQ", " ", onoff, "OFF")
	enum("MULTEQ", "PSMULTEQ:", "", { "AUDYSSEY", "BYP.LR", "FLAT", "OFF" }, "AUDYSSEY")
	enum("DYNVOL", "PSDYNVOL", " ", { "OFF", "LIT", "MED", "HEV" }, "OFF")
	enum("LOM", "PSLOM", " ", onoff, "OFF")
	enum("CINEMA EQ", "PSCINEMA EQ.", "", onoff, "OFF")
	enum("DRC", "PSDRC", " ", { "AUTO", "LOW", "MID", "HI", "OFF" }, "OFF")
	enum("RSTR", "PSRSTR", " ", { "OFF", "LOW", "MED", "HI" }, "OFF")
	enum("NEURAL", "PSNEURAL", " ", onoff, "OFF")
	enum("GEQ", "PSGEQ", " ", onoff, "OFF")
	enum("HEQ", "PSHEQ", " ", onoff, "OFF")
	enum("RSZ", "PSRSZ", " ", { "S", "MS", "M", "ML", "L" }, "M")
	enum("SPV", "PSSPV", " ", onoff, "OFF")
	enum("CES", "PSCES", " ", onoff, "OFF")
	enum("FRONT", "PSFRONT", " ", { "SPA", "SPB", "A+B" }, "SPA")
	enum("SWR", "PSSWR", " ", onoff, "ON")

	local sv = copy_list(self.inputs)
	sv[#sv + 1] = "SOURCE"
	sv[#sv + 1] = "ON"
	sv[#sv + 1] = "OFF"
	enum("SV", "SV", "", sv, "SOURCE")
	enum("SD", "SD", "", { "AUTO", "HDMI", "DIGITAL", "ANALOG", "7.1IN", "NO" }, "AUTO")
	enum("DC", "DC", "", { "AUTO", "PCM", "DTS" }, "AUTO")
	enum("VSMONI", "VSMONI", "", { "AUTO", "1", "2" }, "AUTO")
	enum("VSAUDIO", "VSAUDIO", " ", { "AMP", "TV" }, "AMP")
	enum("VSVPM", "VSVPM", "", { "AUTO", "GAME", "MOVI", "BYP" }, "AUTO")
	enum("VSASP", "VSASP", "", { "NRM", "FUL" }, "NRM")
	enum("VSSC", "VSSC", "", { "48P", "10I", "72P", "10P", "10P24", "4K", "AUTO" }, "AUTO")
	enum("PV", "PV", "", { "OFF", "STD", "MOV", "VVD", "STM", "CTM", "DAY", "NGT" }, "OFF")
	enum("DIM", "DIM", " ", { "BRI", "DIM", "DAR", "OFF" }, "BRI")
	enum("ECO", "ECO", "", { "ON", "AUTO", "OFF" }, "OFF")
	enum("STBY", "STBY", "", { "15M", "30M", "60M", "OFF" }, "OFF")
	enum("Z2STBY", "Z2STBY", "", { "2H", "4H", "8H", "OFF" }, "OFF", "zone2")
	enum("MNZST", "MNZST", " ", onoff, "OFF")
	enum("BTTX", "BTTX", " ", { "ON", "OFF", "SP", "BT" }, "OFF")
	enum("MNMEN", "MNMEN", " ", onoff, "OFF")
	add({ key = "SLP", prefix = "SLP", sep = "", kind = "sleep", default = "OFF" })
	add({ key = "Z2SLP", prefix = "Z2SLP", sep = "", kind = "sleep", default = "OFF",
		zone = "zone2" })

	-- longest prefix first (PSDELAY before PSDEL, Z2SLP before Z2)
	table.sort(defs, function(a, b)
		return #a.prefix > #b.prefix
	end)
	return defs
end

local function def_format(def, v)
	if def.kind == "enum" then
		return v
	elseif def.kind == "sleep" then
		if v == "OFF" then
			return "OFF"
		end
		return string.format("%03d", v)
	elseif def.half then
		return fmt_level(v)
	end
	return string.format("%0" .. def.width .. "d", v)
end

local function def_line(def, v)
	return def.prefix .. def.sep .. def_format(def, v)
end

-- returns the new value, or nil when the text is not a valid value
local function def_parse(def, str, current)
	if def.kind == "enum" then
		return contains(def.values, str) and str or nil
	elseif def.kind == "sleep" then
		if str == "OFF" then
			return "OFF"
		end
		local n = str:match("^(%d%d%d)$")
		n = n and tonumber(n)
		if n and n >= 1 and n <= 120 then
			return n
		end
		return nil
	end
	local v
	if str == "UP" or str == "DOWN" then
		v = (current or def.default) + (str == "UP" and def.step or -def.step)
		if v < def.lo then
			v = def.lo
		elseif v > def.hi then
			v = def.hi
		end
		return v
	elseif def.half then
		v = parse_half(str)
	elseif str:match("^%d+$") then
		v = tonumber(str)
	end
	if v == nil then
		return nil
	end
	if def.off and v == 0 then
		return 0
	end
	if v < def.lo or v > def.hi then
		return nil
	end
	return v
end

-- ---------------------------------------------------------------------
-- construction

function M.new(clock, opts)
	opts = opts or {}
	local self = setmetatable({}, Receiver)
	self.clock = clock
	self.network_control = opts.network_control ~= false
	self.answer_delay_ms = opts.answer_delay_ms or 30
	self.boot_ms = opts.boot_ms or 1500
	-- #47: after it reports the boot over, the receiver still drops sets for settle_ms (seen on
	-- hardware: ZMON echoed after 0.5 s, SIMPLAY 1.0 s after ZMON lost).
	self.settle_ms = opts.settle_ms or 0
	self.settle_until = nil
	self.refuse_delay_ms = opts.refuse_delay_ms or 100
	self.burst_gap_ms = opts.burst_gap_ms or 0
	self.coalesce = opts.coalesce and true or false
	self.zone2_available = opts.zone2_available ~= false
	self.max_volume = opts.max_volume or 98
	self.quick_count = opts.quick_count or 4
	self.speakers = copy_list(opts.speakers or DEFAULT_SPEAKERS)
	self.inputs = copy_list(opts.inputs or DEFAULT_INPUTS)
	self.zone2_inputs = copy_list(opts.zone2_inputs or DEFAULT_ZONE2_INPUTS)
	self.modes = copy_list(opts.surround_modes or DEFAULT_MODES)
	self.input_levels = opts.input_levels or {}
	self.input_modes = opts.input_modes or {}
	self.quick_presets = opts.quick_presets or {}
	self.zone2_quick_presets = opts.zone2_quick_presets or {}
	self.tuner_presets = opts.tuner_presets or {}
	-- stage 3b: what VIALL2? answers (placeholders; identity = false: no answer)
	self.identity = opts.identity ~= false
	self.model = opts.model or "AVR-X2600H"
	self.serial = opts.serial or "DNTEST0000001"
	self.firmware = opts.firmware or "1000-0000-0000-0000"

	self.greyed = {}
	for _, key in ipairs(opts.greyed or {}) do
		self.greyed[key] = true
	end

	self.defs = build_defs(self)
	local settings = {}
	for _, def in ipairs(self.defs) do
		settings[def.key] = def.default
	end
	for key, value in pairs(opts.settings or {}) do
		settings[key] = value
	end

	local on = (opts.power or "on") ~= "standby"
	self.state = {
		unit = on and "on" or "standby",
		main = {
			power = on and "on" or "off",
			input = opts.input or "SAT/CBL",
			volume = opts.volume or 40,
			mute = false,
			surround = opts.surround or "STEREO",
			quick = 0,
		},
		zone2 = {
			power = "off",
			input = "SOURCE",
			volume = 40,
			mute = false,
			quick = 0,
			channels = { FL = 50, FR = 50 },
		},
		settings = settings,
		levels = {},
		tuner = { freq = "008750", am_freq = "053000", fm_freq = "008750",
			preset = "OFF", band = "FM", mode = "AUTO", memory = {} },
	}
	self.state.channels = self:_levels_for(self.state.main.input)

	self.gen = 0
	self.connected = false
	self.refuse_left = 0
	self.silent = false
	self.booting = false
	self.unreachable_flag = false
	self.buffer = ""
	self.entries = {}
	return self
end

-- ---------------------------------------------------------------------
-- peer interface (called by fake_c4)

function Receiver:set_peer(peer)
	self.peer = peer
end

-- A new client connects. false = nobody answers (connect times out).
function Receiver:open()
	if self.unreachable_flag then
		return false
	end
	self.gen = self.gen + 1
	self.connected = true
	self.buffer = ""
	if self.refuse_left > 0 then
		self.refuse_left = self.refuse_left - 1
		local gen = self.gen
		self.refused_gen = gen
		self.clock:after(self.refuse_delay_ms, function()
			if self.gen == gen and self.connected then
				self:drop()
			end
		end)
	end
	return true
end

-- The client closed the socket.
function Receiver:close()
	self.connected = false
	self.gen = self.gen + 1
end

-- The client sent bytes.
function Receiver:receive(data)
	if not self.connected or self.refused_gen == self.gen then
		return
	end
	self.buffer = self.buffer .. data
	while true do
		local cr = self.buffer:find("\r", 1, true)
		if not cr then
			break
		end
		local line = self.buffer:sub(1, cr - 1)
		self.buffer = self.buffer:sub(cr + 1)
		if line ~= "" then
			self:_command(line, "net")
		end
	end
end

-- ---------------------------------------------------------------------
-- output

function Receiver:_log_tx(line)
	self.entries[#self.entries + 1] = { at = self.clock:now(), dir = "tx", line = line }
end

function Receiver:_tx(line, raw)
	if not self.connected or not self.peer then
		return
	end
	self:_log_tx(line)
	self.peer.data(raw and line or (line .. "\r"))
end

-- Send lines after the answer delay (or `delay`), one every gap ms.
function Receiver:_say(lines, gap, delay)
	gap = gap or 0
	delay = delay or self.answer_delay_ms
	local gen = self.gen
	local function alive()
		return self.gen == gen and self.connected and not self.silent
	end
	if self.coalesce and gap == 0 and #lines > 1 then
		self.clock:after(delay, function()
			if alive() then
				for _, line in ipairs(lines) do
					self:_log_tx(line)
				end
				self.peer.data(table.concat(lines, "\r") .. "\r")
			end
		end)
		return
	end
	for i, line in ipairs(lines) do
		self.clock:after(delay + (i - 1) * gap, function()
			if alive() then
				self:_tx(line)
			end
		end)
	end
end

-- ---------------------------------------------------------------------
-- fault hooks and public helpers

-- The receiver closes the connection (peer sees OFFLINE).
function Receiver:drop()
	if self.connected then
		self.connected = false
		self.gen = self.gen + 1
		if self.peer then
			self.peer.offline()
		end
	end
end

-- Stay connected but answer nothing and push nothing.
function Receiver:go_silent(on)
	self.silent = on ~= false
end

function Receiver:resume()
	self.silent = false
end

-- The next n connections are accepted (ONLINE) and closed again after
-- refuse_delay_ms with no data (a second client, R10).
function Receiver:refuse_next(n)
	self.refuse_left = n or 1
end

-- No answer at all to connect (the connect timeout path).
function Receiver:unreachable(on)
	self.unreachable_flag = on ~= false
end

-- Send a line now (CR added) or, with raw, exactly the bytes given.
function Receiver:emit(line, raw)
	self:_tx(line, raw)
end

-- A change made at the panel, the remote or an app: applied and
-- announced as events, with no command from the driver.
function Receiver:front_panel(cmd)
	self:_command(cmd, "panel")
end

-- Every line received and sent: { at = ms, dir = "rx"|"tx", line = text,
-- ignored = reason (rx only, when no state changed) }. A change made with
-- front_panel() is logged as dir = "panel" (then its events as "tx").
function Receiver:log()
	return self.entries
end

function Receiver:set_greyed(key, on)
	self.greyed[key] = on ~= false or nil
end

-- Silent: the receiver does not push a changed limit (INV S2).
function Receiver:set_max_volume(v)
	self.max_volume = v
end

-- ---------------------------------------------------------------------
-- command handling

function Receiver:_gate(line)
	if self.silent then
		return "silent"
	end
	if self.booting then
		return "booting"
	end
	if self.settle_until and self.clock:now() < self.settle_until and not line:match("%?$") then
		return "settling"
	end
	if self.state.unit == "standby" then
		if not self.network_control then
			return "standby, network control off"
		end
		local ok = line:match("%?$") or line == "PWON" or line == "ZMON"
			or (line == "Z2ON" and self.zone2_available)
		if not ok then
			return "standby"
		end
	end
	return nil
end

function Receiver:_command(line, source)
	local entry = { at = self.clock:now(), dir = "rx", line = line }
	if source == "net" then
		self.entries[#self.entries + 1] = entry
		local why = self:_gate(line)
		if why then
			entry.ignored = why
			return
		end
	else
		entry.dir = "panel"
		entry.note = "front panel"
		self.entries[#self.entries + 1] = entry
		if line:match("%?$") then
			return
		end
	end
	local base = line:match("^(.-)%s*%?$")
	local ok, why
	if base then
		ok, why = self:_query(base)
	else
		ok, why = self:_set(line)
	end
	if not ok then
		entry.ignored = why or "unknown or invalid"
	end
end

-- longest registry prefix that fits a set command
function Receiver:_find_def_for_set(line)
	for _, def in ipairs(self.defs) do
		local p = def.prefix
		if line:sub(1, #p) == p then
			local rest = line:sub(#p + 1)
			if def.sep == " " then
				if rest:sub(1, 1) == " " then
					return def, rest:sub(2)
				end
			elseif rest ~= "" then
				return def, rest
			end
		end
	end
	return nil
end

function Receiver:_set(line)
	if line == "PWON" then
		return self:_power("unit")
	elseif line == "PWSTANDBY" then
		return self:_standby()
	elseif line == "ZMON" then
		return self:_power("main")
	elseif line == "ZMOFF" then
		return self:_zone_off("main")
	end

	local def, rest = self:_find_def_for_set(line)
	if def then
		return self:_set_def(def, rest)
	end

	if line:sub(1, 2) == "Z2" then
		return self:_zone2_set(line:sub(3))
	elseif line:sub(1, 2) == "SI" then
		return self:_set_input(line:sub(3))
	elseif line:sub(1, 5) == "MVMAX" then
		return nil, "read only"
	elseif line:sub(1, 2) == "MV" then
		return self:_set_main_volume(line:sub(3))
	elseif line:sub(1, 2) == "MU" then
		return self:_set_mute("main", line:sub(3))
	elseif line:sub(1, 2) == "MS" then
		return self:_set_surround(line:sub(3))
	elseif line:sub(1, 2) == "CV" then
		return self:_set_channel(line:sub(3))
	elseif line:sub(1, 2) == "TF" or line:sub(1, 2) == "TP" or line:sub(1, 2) == "TM" then
		return self:_tuner_set(line)
	end
	return nil
end

-- ---------------------------------------------------------------------
-- power

function Receiver:_standby()
	local st = self.state
	local lines = { "PWSTANDBY" }
	if st.unit ~= "standby" then
		lines[#lines + 1] = "ZMOFF"
		if self.zone2_available and st.zone2.power == "on" then
			lines[#lines + 1] = "Z2OFF"
		end
	end
	st.unit = "standby"
	st.main.power = "off"
	st.zone2.power = "off"
	self:_say(lines)
	return true
end

function Receiver:_zone_off(zone)
	local st = self.state
	if zone == "main" then
		st.main.power = "off"
		self:_say({ "ZMOFF" })
	else
		if not self.zone2_available then
			return nil, "zone 2 unavailable"
		end
		st.zone2.power = "off"
		self:_say({ "Z2OFF" })
	end
	return true
end

-- which: "unit" (PWON), "main" (ZMON) or "zone2" (Z2ON)
function Receiver:_power(which)
	local st = self.state
	if which == "zone2" and not self.zone2_available then
		return nil, "zone 2 unavailable"
	end
	local function apply()
		local lines = {}
		if st.unit ~= "on" or which == "unit" then
			lines[#lines + 1] = "PWON"
		end
		st.unit = "on"
		if which ~= "zone2" then
			st.main.power = "on"
			lines[#lines + 1] = "ZMON"
		else
			st.zone2.power = "on"
			lines[#lines + 1] = "Z2ON"
		end
		return lines
	end
	if st.unit == "standby" then
		-- the unit boots: nothing is answered until boot_ms has passed
		self.booting = true
		self.clock:after(self.boot_ms, function()
			self.booting = false
			if self.settle_ms > 0 then
				self.settle_until = self.clock:now() + self.settle_ms
			end
			self:_say(apply(), 0, 0) -- the first answer comes when the boot ends
		end)
		return true
	end
	self:_say(apply())
	return true
end

-- ---------------------------------------------------------------------
-- sets

function Receiver:_set_def(def, str)
	if def.zone == "zone2" and not self.zone2_available then
		return nil, "zone 2 unavailable"
	end
	if self.greyed[def.key] then
		return nil, "greyed"
	end
	local v = def_parse(def, str, self.state.settings[def.key])
	if v == nil then
		return nil, "invalid value"
	end
	self.state.settings[def.key] = v
	self:_say({ def_line(def, v) })
	return true
end

function Receiver:_levels_for(input)
	local levels = self.state.levels
	if not levels[input] then
		local lv = {}
		local profile = self.input_levels[input] or {}
		for _, ch in ipairs(self.speakers) do
			lv[ch] = profile[ch] or 50
		end
		levels[input] = lv
	end
	return levels[input]
end

-- Moves to input `name` and returns the lines the receiver reports:
-- SI, the CV lines whose level changed, then the old and the new MS.
function Receiver:_input_burst(name, mode)
	local st = self.state
	local main = st.main
	local old_levels = st.channels
	local old_mode = main.surround
	local old_input = main.input
	main.input = name
	local lines = { "SI" .. name }
	if name ~= old_input then
		st.channels = self:_levels_for(name)
		for _, ch in ipairs(self.speakers) do
			if st.channels[ch] ~= old_levels[ch] then
				lines[#lines + 1] = "CV" .. ch .. " " .. fmt_level(st.channels[ch])
			end
		end
	end
	local new_mode = mode or self.input_modes[name] or old_mode
	main.surround = new_mode
	lines[#lines + 1] = "MS" .. old_mode
	lines[#lines + 1] = "MS" .. new_mode
	return lines
end

function Receiver:_set_input(name)
	if self.greyed["SI"] then
		return nil, "greyed"
	end
	if not contains(self.inputs, name) then
		return nil, "input not available"
	end
	self:_say(self:_input_burst(name), self.burst_gap_ms)
	return true
end

local function clamp_volume(v, max)
	if v < 0 then
		return 0
	elseif v > max then
		return max
	end
	return v
end

function Receiver:_set_main_volume(arg)
	local st = self.state.main
	local v
	if arg == "UP" then
		v = st.volume + 0.5
	elseif arg == "DOWN" then
		v = st.volume - 0.5
	else
		v = parse_half(arg)
	end
	if v == nil then
		return nil, "invalid value"
	end
	st.volume = clamp_volume(v, self.max_volume)
	self:_say({ "MV" .. fmt_half(st.volume, 2) })
	return true
end

function Receiver:_set_mute(zone, arg)
	if arg ~= "ON" and arg ~= "OFF" then
		return nil, "invalid value"
	end
	local st = self.state[zone]
	st.mute = arg == "ON"
	local prefix = zone == "main" and "MU" or "Z2MU"
	self:_say({ prefix .. arg })
	return true
end

function Receiver:_set_surround(arg)
	local st = self.state.main
	local quick = arg:match("^QUICK(%d+)$")
	if quick then
		return self:_quick_recall("main", tonumber(quick))
	end
	quick = arg:match("^QUICK(%d+) MEMORY$")
	if quick then
		return self:_quick_store("main", tonumber(quick))
	end
	local mode = arg
	if arg == "LEFT" or arg == "RIGHT" then
		for i, m in ipairs(self.modes) do
			if m == st.surround then
				local j = i + (arg == "RIGHT" and 1 or -1)
				if j < 1 then
					j = #self.modes
				elseif j > #self.modes then
					j = 1
				end
				mode = self.modes[j]
			end
		end
	end
	if not contains(self.modes, mode) then
		return nil, "mode not available"
	end
	if self.greyed["MS"] then
		return nil, "greyed"
	end
	local old = st.surround
	st.surround = mode
	self:_say({ "MS" .. old, "MS" .. mode }, self.burst_gap_ms)
	return true
end

function Receiver:_set_channel(arg)
	local st = self.state
	if arg == "ZRL" then
		for _, ch in ipairs(self.speakers) do
			st.channels[ch] = 50
		end
		local lines = {}
		for _, ch in ipairs(self.speakers) do
			lines[#lines + 1] = "CV" .. ch .. " " .. fmt_level(st.channels[ch])
		end
		lines[#lines + 1] = "CVEND"
		self:_say(lines)
		return true
	end
	local ch, val = arg:match("^(%u+) (.+)$")
	if not ch or st.channels[ch] == nil then
		return nil, "no such speaker"
	end
	if self.greyed["CV" .. ch] or self.greyed["CV"] then
		return nil, "greyed"
	end
	local v
	if val == "UP" or val == "DOWN" then
		v = st.channels[ch] + (val == "UP" and 0.5 or -0.5)
		v = math.max(38, math.min(62, v))
	else
		v = parse_half(val)
		-- 00 is "off", valid for the subwoofer only
		if v == nil or (v == 0 and ch ~= "SW") or (v ~= 0 and (v < 38 or v > 62)) then
			return nil, "invalid value"
		end
	end
	st.channels[ch] = v
	self:_say({ "CV" .. ch .. " " .. fmt_level(v) })
	return true
end

-- ---------------------------------------------------------------------
-- Quick Select (probe: 4 per zone)

function Receiver:_quick_recall(zone, n)
	if n < 1 or n > self.quick_count then
		return nil, "no such quick select"
	end
	local st = self.state
	if zone == "main" then
		st.main.quick = n
		local preset = self.quick_presets[n] or {}
		local lines = { "MSQUICK" .. n }
		if preset.input then
			for _, l in ipairs(self:_input_burst(preset.input, preset.surround)) do
				lines[#lines + 1] = l
			end
		elseif preset.surround then
			local old = st.main.surround
			st.main.surround = preset.surround
			lines[#lines + 1] = "MS" .. old
			lines[#lines + 1] = "MS" .. preset.surround
		end
		if preset.volume then
			st.main.volume = clamp_volume(preset.volume, self.max_volume)
			lines[#lines + 1] = "MV" .. fmt_half(st.main.volume, 2)
		end
		self:_say(lines, self.burst_gap_ms)
	else
		if not self.zone2_available then
			return nil, "zone 2 unavailable"
		end
		st.zone2.quick = n
		local preset = self.zone2_quick_presets[n] or {}
		local lines = { "Z2QUICK" .. n }
		if preset.input then
			st.zone2.input = preset.input
			lines[#lines + 1] = "Z2" .. preset.input
		end
		if preset.volume then
			st.zone2.volume = preset.volume
			lines[#lines + 1] = "Z2" .. fmt_half(preset.volume, 2)
		end
		self:_say(lines, self.burst_gap_ms)
	end
	return true
end

function Receiver:_quick_store(zone, n)
	if n < 1 or n > self.quick_count then
		return nil, "no such quick select"
	end
	local st = self.state
	if zone == "main" then
		self.quick_presets[n] = {
			input = st.main.input, volume = st.main.volume, surround = st.main.surround,
		}
		st.main.quick = n
		self:_say({ "MSQUICK" .. n })
	else
		if not self.zone2_available then
			return nil, "zone 2 unavailable"
		end
		self.zone2_quick_presets[n] = { input = st.zone2.input, volume = st.zone2.volume }
		st.zone2.quick = n
		self:_say({ "Z2QUICK" .. n })
	end
	return true
end

-- ---------------------------------------------------------------------
-- Zone 2

function Receiver:_zone2_set(rest)
	if not self.zone2_available then
		return nil, "zone 2 unavailable"
	end
	local st = self.state.zone2
	if rest == "ON" then
		return self:_power("zone2")
	elseif rest == "OFF" then
		return self:_zone_off("zone2")
	elseif rest:sub(1, 2) == "MU" then
		return self:_set_mute("zone2", rest:sub(3))
	elseif rest:match("^QUICK%d+$") then
		return self:_quick_recall("zone2", tonumber(rest:match("%d+")))
	elseif rest:match("^QUICK%d+ MEMORY$") then
		return self:_quick_store("zone2", tonumber(rest:match("%d+")))
	elseif rest:sub(1, 2) == "CV" then
		local ch, val = rest:match("^CV(%u+) (.+)$")
		local v = val and parse_half(val)
		if not ch or st.channels[ch] == nil or not v or v < 38 or v > 62 then
			return nil, "invalid value"
		end
		st.channels[ch] = v
		self:_say({ "Z2CV" .. ch .. " " .. fmt_level(v) })
		return true
	elseif rest == "UP" or rest == "DOWN" or rest:match("^%d+$") then
		local v
		if rest == "UP" then
			v = st.volume + 0.5
		elseif rest == "DOWN" then
			v = st.volume - 0.5
		else
			v = parse_half(rest)
		end
		if v == nil then
			return nil, "invalid value"
		end
		st.volume = clamp_volume(v, 98)
		self:_say({ "Z2" .. fmt_half(st.volume, 2) })
		return true
	elseif contains(self.zone2_inputs, rest) then
		st.input = rest
		self:_say({ "Z2" .. rest })
		return true
	end
	return nil, "input not available"
end

-- ---------------------------------------------------------------------
-- tuner (stage3-design 3.1: six digits, `nnnn.nn` with the point removed: FM 010570 =
-- 105.70 MHz, AM 101000 = 1010 kHz; AM values are >= 050000, FM values <= 010800)

function Receiver:_tuner_event_freq()
	return "TFAN" .. self.state.tuner.freq
end

function Receiver:_tuner_preset_line()
	local p = self.state.tuner.preset
	if p == "OFF" then
		return "TPANOFF"
	end
	return string.format("TPAN%02d", p)
end

function Receiver:_tuner_set(line)
	local t = self.state.tuner
	local arg = line:match("^TFAN(.+)$")
	if arg then
		local freq
		if arg == "UP" or arg == "DOWN" then
			local n = tonumber(t.freq)
			local step = n >= 50000 and 1000 or 20
			n = n + (arg == "UP" and step or -step)
			if n < 0 then
				n = 0
			end
			freq = string.format("%06d", n)
		elseif arg:match("^%d%d%d%d%d%d$") then
			freq = arg
		else
			return nil, "invalid value"
		end
		t.freq = freq
		if tonumber(freq) >= 50000 then
			t.am_freq = freq
			t.band = "AM"
		else
			t.fm_freq = freq
			t.band = "FM"
		end
		local lines = { "TFAN" .. freq }
		if t.preset ~= "OFF" then
			t.preset = "OFF"
			lines[#lines + 1] = "TPANOFF"
		end
		self:_say(lines)
		return true
	end

	arg = line:match("^TPAN(.+)$")
	if arg then
		local lines = {}
		if arg == "UP" or arg == "DOWN" then
			local cur = t.preset == "OFF" and 0 or t.preset
			cur = cur + (arg == "UP" and 1 or -1)
			if cur < 1 then
				cur = 56
			elseif cur > 56 then
				cur = 1
			end
			arg = string.format("%02d", cur)
		end
		local mem = arg:match("^MEM(%d*)$")
		if mem then
			local n = mem ~= "" and tonumber(mem) or (t.preset ~= "OFF" and t.preset or nil)
			if not n or n < 1 or n > 56 then
				return nil, "invalid preset"
			end
			t.memory[n] = t.freq
			t.preset = n
			self:_say({ self:_tuner_preset_line() })
			return true
		end
		local n = arg:match("^(%d%d)$")
		n = n and tonumber(n)
		if not n or n < 1 or n > 56 then
			return nil, "invalid preset"
		end
		t.preset = n
		local stored = t.memory[n] or self.tuner_presets[n]
		if stored and stored ~= t.freq then
			t.freq = stored
			lines[#lines + 1] = "TFAN" .. stored
		end
		lines[#lines + 1] = self:_tuner_preset_line()
		self:_say(lines)
		return true
	end

	arg = line:match("^TMAN(.+)$")
	if arg then
		if arg == "AM" or arg == "FM" then
			t.band = arg
			t.freq = arg == "AM" and t.am_freq or t.fm_freq
			self:_say({ "TMAN" .. arg, "TFAN" .. t.freq })
			return true
		elseif arg == "AUTO" or arg == "MANUAL" then
			t.mode = arg
			self:_say({ "TMAN" .. arg })
			return true
		end
		return nil, "invalid value"
	end
	return nil
end

-- ---------------------------------------------------------------------
-- queries (every command with an event answers its own query)

function Receiver:_query(base)
	local st = self.state
	if base == "PW" then
		self:_say({ st.unit == "on" and "PWON" or "PWSTANDBY" })
	elseif base == "ZM" then
		self:_say({ st.main.power == "on" and "ZMON" or "ZMOFF" })
	elseif base == "Z2" then
		if not self.zone2_available then
			return nil, "zone 2 unavailable"
		end
		local z = st.zone2
		self:_say({
			z.power == "on" and "Z2ON" or "Z2OFF",
			"Z2" .. z.input,
			"Z2" .. fmt_half(z.volume, 2),
			z.mute and "Z2MUON" or "Z2MUOFF",
		})
	elseif base == "Z2MU" then
		if not self.zone2_available then
			return nil, "zone 2 unavailable"
		end
		self:_say({ st.zone2.mute and "Z2MUON" or "Z2MUOFF" })
	elseif base == "Z2QUICK" then
		if not self.zone2_available then
			return nil, "zone 2 unavailable"
		end
		self:_say({ "Z2QUICK" .. st.zone2.quick })
	elseif base == "Z2CV" then
		if not self.zone2_available then
			return nil, "zone 2 unavailable"
		end
		self:_say({
			"Z2CVFL " .. fmt_level(st.zone2.channels.FL),
			"Z2CVFR " .. fmt_level(st.zone2.channels.FR),
		})
	elseif base == "SI" then
		self:_say({ "SI" .. st.main.input })
	elseif base == "MV" then
		self:_say({
			"MV" .. fmt_half(st.main.volume, 2),
			"MVMAX " .. fmt_half(self.max_volume, 2),
		})
	elseif base == "MU" then
		self:_say({ st.main.mute and "MUON" or "MUOFF" })
	elseif base == "MS" then
		self:_say({ "MS" .. st.main.surround })
	elseif base == "MSQUICK" then
		self:_say({ "MSQUICK" .. st.main.quick })
	elseif base == "CV" then
		local lines = {}
		for _, ch in ipairs(self.speakers) do
			lines[#lines + 1] = "CV" .. ch .. " " .. fmt_level(st.channels[ch])
		end
		lines[#lines + 1] = "CVEND"
		self:_say(lines)
	elseif base == "TFAN" then
		self:_say({ self:_tuner_event_freq() })
	elseif base == "TPAN" then
		self:_say({ self:_tuner_preset_line() })
	elseif base == "VIALL2" then
		if not self.identity then
			return nil, "no identity reply"
		end
		self:_say({ "VIALL2" .. self.model, "VIALL2S/N." .. self.serial, "VIALL2MAIN:" .. self.firmware })
	elseif base == "TMAN" then
		self:_say({ "TMAN" .. st.tuner.band, "TMAN" .. st.tuner.mode })
	else
		for _, def in ipairs(self.defs) do
			if def.prefix == base then
				if def.zone == "zone2" and not self.zone2_available then
					return nil, "zone 2 unavailable"
				end
				self:_say({ def_line(def, st.settings[def.key]) })
				return true
			end
		end
		return nil
	end
	return true
end

return M
