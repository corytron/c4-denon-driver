-- RealAVR: the tuner proxy (binding 5002): Control4 tuner commands to the receiver, notifications from it.
-- Copyright 2026 Cory Fair. Apache-2.0.
--
-- Contract: docs/stage3-design.md section 3 (and 0, 7, 8, 9); docs/stage2-design.md section 4 for the shape;
-- docs/design.md D3, D24.
-- Proxy protocol (docs-driverworks-proxyprotocol, read-only, nothing copied):
--   25_tuner_capabilities: has_tune_up_down, has_channel_up_down, has_preset_up_down, has_discrete_preset,
--     has_discrete_channel_select, has_feedback, preset_count, preface_band_with_tuner (those are tuner
--     capabilities); audio_consumer_count, video_consumer_count and has_provider_count describe consumers
--     and providers of any device, and selection_delay is a delay, so they are not tuner capabilities of this
--     driver (the driver does not set them); has_toad_input_select and has_discrete_input_select are tuner
--     capabilities too, but the contract sets neither.
--   26_tuner_protocol_notifications: _2 INPUT_CHANGED then _1 CHANNEL_CHANGED at once; BANDTYPE is always sent.
--   27_tuner_proxy_commands: _27.5 SET_CHANNEL (CHANNEL, BANDTYPE), _28 SET_PRESET, _42/_43 TUNE_DOWN/UP,
--     _21/_22 PRESET_DOWN/UP, _23/_24 PULSE_CHANNEL_DOWN/UP (the contract spells them PULSE_CH_*; both are
--     taken), START_/STOP_/SEARCH_ pages, digits, ON/OFF.
--   The pages name the SET_PRESET parameter "PresetNum" and show no SET_INPUT for the tuner: both PRESET and
--   PRESETNUM are read, and SET_INPUT is handled as the contract says (the room's input pathing may send it).
--
-- Frequencies (stage3-design 3.1): the receiver speaks `nnnn.nn` with the point removed. FM is held in
-- 10 kHz units (10570 = 105.70 MHz, what the proxy's FM channel is), AM in kHz.
-- No tuner command selects the receiver's input (rooms do, K18). D3: notifications come only from state.

local M = {}

M.BINDING = 5002
M.ANTENNA = { AM = 3020, FM = 3021 }

-- US limits (PP 26 _1/_2): what INPUT_CHANGED reports and what SET_CHANNEL accepts
M.LIMITS = {
	FM = { min = 8750, max = 10790, spacing = 20, bandtype = "FMBand" },
	AM = { min = 520, max = 1710, spacing = 10, bandtype = "AMBand" }, -- #51: 520 as the stock driver reports
}
-- #51 (PF5): the queue holds this long after a band select, so the frequency that follows is not lost
-- (the stock driver: 2 s after FM, its input pause of 1.25 s after AM). Carried as meta.pause_ms.
M.BAND_PAUSE_MS = { FM = 2000, AM = 1250 }

local function squash(k)
	return (tostring(k):upper():gsub("[^%w]", ""))
end

-- The first parameter whose squashed name is one of the wanted names.
local function param(params, ...)
	if type(params) ~= "table" then
		return nil
	end
	for _, want in ipairs({ ... }) do
		for k, v in pairs(params) do
			if squash(k) == want then
				return v
			end
		end
	end
	return nil
end

local function round(x)
	return math.floor(x + 0.5)
end

local function band_of_bandtype(v)
	if v == nil then
		return nil
	end
	local s = squash(v)
	if s == "FM" or s == "FMBAND" then
		return "FM"
	elseif s == "AM" or s == "AMBAND" then
		return "AM"
	end
	return nil
end

-- AM kHz are below 5000; FM 10 kHz units are above (8750 and up).
local function band_of_value(v)
	return v >= 5000 and "FM" or "AM"
end

-- CHANNEL and BANDTYPE -> band, value in the state's unit (FM 10 kHz, AM kHz); nil when not usable.
function M.resolve_channel(channel, bandtype)
	local text = tostring(channel or "")
	local n = tonumber(text)
	if n == nil then
		return nil
	end
	local band = band_of_bandtype(bandtype)
	local value
	if text:find("%.") then
		-- "105.7": MHz
		if band == "AM" then
			value = round(n)
		else
			band = "FM"
			value = round(n * 100)
		end
	elseif band == "FM" then
		value = (n >= 8750) and round(n) or round(n * 100)
	elseif band == "AM" then
		value = round(n)
	elseif n >= 8750 then
		band, value = "FM", round(n)
	elseif n >= M.LIMITS.AM.min and n <= M.LIMITS.AM.max then
		band, value = "AM", round(n)
	else
		return nil
	end
	local lim = M.LIMITS[band]
	if value < lim.min or value > lim.max then
		return nil
	end
	return band, value
end

-- State value -> the wire digits (FM 10570 -> 010570, AM 1010 -> 101000).
local function wire_freq(band, value)
	if band == "AM" then
		return string.format("TFAN%06d", value * 100)
	end
	return string.format("TFAN%06d", value)
end

local PULSE_TUNE = {
	TUNE_UP = "TFANUP", TUNE_DOWN = "TFANDOWN", PULSE_TUNE_UP = "TFANUP", PULSE_TUNE_DOWN = "TFANDOWN",
	SKIP_FWD = "TFANUP", SKIP_REV = "TFANDOWN", -- #51 (PF7)
}
local PULSE_PRESET = {
	PULSE_CH_UP = "TPANUP", PULSE_CH_DOWN = "TPANDOWN",
	PULSE_CHANNEL_UP = "TPANUP", PULSE_CHANNEL_DOWN = "TPANDOWN",
	PRESET_UP = "TPANUP", PRESET_DOWN = "TPANDOWN",
	START_CH_UP = "TPANUP", START_CH_DOWN = "TPANDOWN", -- #51 (PF7): one step a press; the STOP_ is ignored
}
local IGNORED = {
	ON = true, OFF = true, RECALL = true, BACK = true, CANCEL = true, INFO = true, STAR = true, POUND = true,
	DASH = true, HYPHEN = true, PAGE_UP = true, PAGE_DOWN = true,
}

local function is_ignored(cmd)
	return IGNORED[cmd] or cmd:match("^START_") or cmd:match("^STOP_") or cmd:match("^SCAN_")
		or cmd:match("^SEARCH_") or cmd:match("^NUMBER%d$")
end

local Tuner = {}
Tuner.__index = Tuner

-- tuner.new(deps, session, notify): notify(binding, command, params) is C4:SendToProxy;
-- deps is {now, after, log}. Nothing here arms a timer.
function M.new(deps, session, notify)
	return setmetatable({ deps = deps, session = session, notify_fn = notify, stopped = false,
		active = false }, Tuner)
end

function Tuner:_info(msg)
	self.deps.log.info("tuner: " .. msg)
end

function Tuner:_debug(msg)
	self.deps.log.debug("tuner: " .. msg)
end

function Tuner:_get(path)
	return self.session:state():get(path)
end

function Tuner:_notify(command, params)
	if self.stopped then
		return
	end
	self.notify_fn(M.BINDING, command, params or {})
end

-- A band select: the queue then holds for M.BAND_PAUSE_MS (kind "input" is the existing hold of the
-- input pause, a floor; meta.pause_ms is the exact time).
local function band_meta(band, name)
	return { kind = "input", key = "TM", name = name, pause_ms = M.BAND_PAUSE_MS[band] }
end

function Tuner:_set_band(band)
	local cmd = band == "AM" and "TMANAM" or "TMANFM"
	self.session:set(cmd, band_meta(band, "Tuner Band"), "tuner.band", band)
end

-- Stands in for the session while offline: sends nothing, knows nothing.
local OFFLINE_SESSION = {
	send = function() end,
	set = function() end,
	state = function()
		return { get = function() end }
	end,
	link_state = function()
		return "idle"
	end,
}

-- -> "sent" | "ignored" | "refused" | "stopped" | "offline" | nil (not a tuner command)
function Tuner:command(cmd, params)
	if self.stopped then
		return "stopped"
	end
	cmd = tostring(cmd or ""):upper()
	if self.session:link_state() ~= "connected" then
		-- Not queued for the next connect (stage 3 review M2): a tuner jumping to a station hours later is
		-- worse than nothing. A dry run against a session that sends nothing says whether it was ours.
		local real = self.session
		self.session = OFFLINE_SESSION
		local r = self:_dispatch(cmd, params or {})
		self.session = real
		if r == nil then
			return nil
		end
		self:_info(cmd .. " not sent: the receiver is not connected")
		return "offline"
	end
	return self:_dispatch(cmd, params)
end

function Tuner:_dispatch(cmd, params)
	local session = self.session
	if cmd == "SET_CHANNEL" then
		local ch = param(params, "CHANNEL", "CHANNELNUMBER")
		local band, value = M.resolve_channel(ch, param(params, "BANDTYPE"))
		if not band then
			self:_info("SET_CHANNEL " .. tostring(ch) .. " refused: not a channel")
			return "refused"
		end
		if self:_get("tuner.band") ~= band then
			-- the band first; the receiver answers with the band's last frequency, ours follows
			session:send(band == "AM" and "TMANAM" or "TMANFM", band_meta(band))
		end
		session:set(wire_freq(band, value), { kind = "set", key = "TF", name = "Tuner Frequency" },
			"tuner.freq", value)
		return "sent"
	elseif PULSE_TUNE[cmd] then
		session:send(PULSE_TUNE[cmd], { kind = "set" })
		return "sent"
	elseif PULSE_PRESET[cmd] then
		session:send(PULSE_PRESET[cmd], { kind = "set" })
		return "sent"
	elseif cmd == "SET_PRESET" then
		local p = tonumber(param(params, "PRESET", "PRESETNUM", "PRESETNUMBER"))
		local n = p and (math.floor(p) + 1)
		if not n or n < 1 or n > 56 then
			self:_info("SET_PRESET " .. tostring(p) .. " refused: outside 1-56")
			return "refused"
		end
		session:set(string.format("TPAN%02d", n), { kind = "set", key = "TP", name = "Tuner Preset" },
			"tuner.preset", n)
		return "sent"
	elseif cmd == "INPUT_TOGGLE" then
		-- #51 (PF7): flips AM and FM from the band the receiver last reported
		local band = self:_get("tuner.band")
		if band ~= "AM" and band ~= "FM" then
			self:_info("INPUT_TOGGLE refused: the band is not known yet")
			return "refused"
		end
		self:_set_band(band == "AM" and "FM" or "AM")
		return "sent"
	elseif cmd == "REQUEST_CURRENT_MEDIA_INFO" then
		-- #51 (PF7): read the band and the frequency again; the answers reach the proxy through state
		session:send("TMAN?", { kind = "query", key = "tuner:TMAN?" })
		session:send("TFAN?", { kind = "query", key = "tuner:TFAN?" })
		return "sent"
	elseif cmd == "SET_INPUT" then
		local id = tonumber(param(params, "INPUT", "INPUTBINDINGID"))
		if id == M.ANTENNA.AM then
			self:_set_band("AM")
			return "sent"
		elseif id == M.ANTENNA.FM then
			self:_set_band("FM")
			return "sent"
		end
		self:_info("SET_INPUT " .. tostring(id) .. " ignored: not a tuner antenna")
		return "ignored"
	elseif is_ignored(cmd) then
		self:_info(cmd .. " ignored: no ramps, search or plain ON/OFF (D24)")
		return "ignored"
	end
	self:_debug("command " .. tostring(cmd) .. " unknown")
	return nil
end

-- INPUT_CHANGED then CHANNEL_CHANGED at once (PP 26 _1, _2), from state only. Nothing while the
-- stored band and frequency disagree: a band report arrives just before its frequency.
function Tuner:_notify_channel()
	local freq, band = self:_get("tuner.freq"), self:_get("tuner.band")
	if freq == nil or band == nil or band_of_value(freq) ~= band then
		return
	end
	local lim = M.LIMITS[band]
	self:_notify("INPUT_CHANGED", {
		INPUT = M.ANTENNA[band], BANDTYPE = lim.bandtype,
		MINCHANNEL = lim.min, MAXCHANNEL = lim.max, CHANNELSPACING = lim.spacing,
	})
	self:_notify("CHANNEL_CHANGED", { CHANNEL = freq })
end

-- #51 (PF6): the tuner proxy is ON while the main zone is on with the tuner as its input, from the
-- receiver's reports only. ON then the channel (from state) when it becomes so; OFF when it stops.
function Tuner:_follow_input()
	-- FU7 (#61 m2): a unit in standby is OFF, whatever a stale main.power says
	local want = self:_get("main.input") == "TUNER" and self:_get("main.power") == "on"
		and self:_get("unit.power") ~= "standby"
	if want == self.active then
		return false
	end
	self.active = want
	if want then
		self:_notify("ON", {})
		self:_notify_channel()
	else
		self:_notify("OFF", {})
	end
	return want
end

function Tuner:on_change(path)
	if self.stopped then
		return
	end
	if path == "tuner.freq" or path == "tuner.band" then
		self:_notify_channel()
	elseif path == "main.input" or path == "main.power" or path == "unit.power" then
		self:_follow_input()
	end
end

-- The connect read is silent (K30): the proxy gets the tuner once from the state.
function Tuner:on_probe_done()
	if self.stopped or self.session:link_state() ~= "connected" then
		return
	end
	if not self:_follow_input() then -- when it turns the proxy ON, the channel went out with it
		self:_notify_channel()
	end
end

function Tuner:stop()
	self.stopped = true
end

return M
