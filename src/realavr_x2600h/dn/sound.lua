-- RealAVR: the receiver proxy's sound side (binding 5001): surround mode, bass and treble.
-- Copyright 2026 Cory Fair. Apache-2.0.
--
-- Contract: docs/stage3-design.md section 2.2; docs/surround-design.md (SM3-SM5, #57); docs/design.md D3, D20.
-- Same shape as dn.avproxy (docs/stage2-design.md section 4): command(cmd, params), on_change, on_probe_done, stop.
-- Proxy protocol: docs-driverworks-proxyprotocol 21_receiver_proxy_commands (_46 SET_SURROUND_MODE,
-- _35 PULSE_SUR_UP, _43 SET_BASS_LEVEL, _47 SET_TREBLE_LEVEL, _32/_33 and _38/_39 pulses, _53/_54 and
-- _61/_62 starts, _67/_68 and _75/_76 stops) and 20_receiver_protocol_notifications (_11, _3, _9).
-- The proxy documents no "next"/"previous" surround command, only PULSE_SUR_UP (cycle through the
-- presets), which is sent as MSRIGHT. Parameter names are matched without regard to case or separators.
--
-- Notifications come only from what the receiver said (D3), never as the echo of a command.
-- Levels are the receiver's own numbers (44..56, 50 = 0 dB), as the stock driver uses.

local surround = require("dn.surround")
local speakers = require("dn.speakers")

local M = {}

M.BINDING = 5001
M.MAIN_OUTPUT = 4000
M.TARGET_MS = 5000 -- a level asked for counts as the base of a step while its echo may still come
M.MIN = 44
M.MAX = 56
M.CENTER = 50

local TONES = {
	BASS = { key = "BAS", wire = "PSBAS", name = "Bass", changed = "BASS_LEVEL_CHANGED" },
	TREBLE = { key = "TRE", wire = "PSTRE", name = "Treble", changed = "TREBLE_LEVEL_CHANGED" },
}

local function squash(k)
	return (tostring(k):upper():gsub("[^%w]", ""))
end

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

-- Only the main zone has surround and tone: no OUTPUT, 4000 (audio) and 2000 (video) mean main.
local function is_main(params)
	local out = tonumber(param(params, "OUTPUT", "OUTPUTBINDINGID"))
	return out == nil or out == M.MAIN_OUTPUT or out == 2000
end

-- 50 -> "50". Bass and treble take whole dB only (inventory section 8): "PSBAS 505" is ignored by the receiver.
local function level_text(n)
	return string.format("%02d", n)
end

-- FU10 (#23 m7): rounded to the receiver's step (1 dB) before it is sent, then held to 44..56.
local function clamp_level(n)
	n = math.floor(n + 0.5)
	if n < M.MIN then
		return M.MIN
	elseif n > M.MAX then
		return M.MAX
	end
	return n
end

local Sound = {}
Sound.__index = Sound

-- sound.new(deps, session, notify, opts): notify(binding, command, params) is C4:SendToProxy.
-- opts (SM5): layout() -> the speaker layout (dn.speakers) or nil when unknown; refuse(text) puts text into
-- Last Refused.
function M.new(deps, session, notify, opts)
	opts = opts or {}
	return setmetatable({
		deps = deps,
		session = session,
		notify_fn = notify,
		layout_fn = opts.layout or function()
			return nil
		end,
		refuse_fn = opts.refuse or function() end,
		stopped = false,
		tgt = {}, -- tone key -> {level, at}: the last level asked for
	}, Sound)
end

function Sound:_info(msg)
	self.deps.log.info("sound: " .. msg)
end

function Sound:_debug(msg)
	self.deps.log.debug("sound: " .. msg)
end

function Sound:_connected()
	return not self.stopped and self.session:link_state() == "connected"
end

function Sound:_notify(command, params)
	if self.stopped then
		return
	end
	params.OUTPUT = M.MAIN_OUTPUT
	self.notify_fn(M.BINDING, command, params)
end

-- ---------------------------------------------------------------------
-- sends (through session:set so D17 tracks the echo)

-- Bass and treble only act while the tone control is on (R-tone): turn it on first when the receiver
-- does not say it is on.
function Sound:_tone_on()
	if self.session:state():get("settings.TONE CTRL") ~= "ON" then
		self.session:set("PSTONE CTRL ON", { kind = "set", key = "TONE", name = "Tone control" },
			"settings.TONE CTRL", "ON")
	end
end

function Sound:_set_level(t, level)
	level = clamp_level(level)
	self:_tone_on()
	self.session:set(t.wire .. " " .. level_text(level), { kind = "set", key = t.key, name = t.name },
		"settings." .. t.key, level - M.CENTER)
	self.tgt[t.key] = { level = level, at = self.deps.now() }
	return level
end

-- The base of a step: the last level asked for while its echo may still come, else the state.
function Sound:_base(t)
	local r = self.tgt[t.key]
	if r and self.deps.now() - r.at < M.TARGET_MS then
		return r.level
	end
	local db = self.session:state():get("settings." .. t.key)
	if type(db) == "number" then
		return M.CENTER + db
	end
	return nil
end

-- One 1 dB step. Returns "sent", or "ignored" when the level is already at the limit.
function Sound:_pulse(t, dir)
	local base = self:_base(t)
	if base == nil then
		-- level unknown: let the receiver step from where it is
		self:_tone_on()
		self.session:send(t.wire .. (dir > 0 and " UP" or " DOWN"), { kind = "set", key = t.key, name = t.name })
		self.tgt[t.key] = nil
		return "sent"
	end
	local new = clamp_level(base + dir)
	if new == base then
		self:_debug(t.name .. " step: at the limit")
		return "ignored"
	end
	self:_set_level(t, new)
	return "sent"
end

-- ---------------------------------------------------------------------
-- commands

local HANDLERS = {}

-- SM3 and SM4: what an id may be. A Quick Select (SM1) is recalled, a category (Movie, Music, Game) recalls
-- the last mode chosen on it, a retired entry is refused, a mode the speaker layout cannot have is refused
-- (SM5), and anything else is sent and its echo awaited.
HANDLERS.SET_SURROUND_MODE = function(self, _, params)
	local id = param(params, "SURROUNDMODE", "SURROUNDMODEID", "MODE")
	local rec = surround.by_id(id)
	if not rec then
		self:_info("SET_SURROUND_MODE refused: unknown mode id " .. tostring(id))
		return "refused"
	end
	if rec.kind == "retired" then
		self:_info("SET_SURROUND_MODE refused: " .. rec.name .. " is not on this model")
		self.refuse_fn("Surround mode not on this model")
		return "refused"
	end
	if rec.kind == "quick" then
		local zone2 = rec.zone == 1
		-- the same send and echo as the Quick Select Recall command
		self.session:set(surround.command(rec.id), { kind = "set", key = zone2 and "Z2QUICK" or "MSQUICK",
			name = rec.name }, zone2 and "zone2.quick" or "main.quick", rec.number)
		return "sent"
	end
	local meta = { kind = "set", key = "MS", name = "Surround mode" }
	if rec.kind == "category" then
		-- the receiver reports the decoder it picks, never the category (SM3, D17): no echo to wait for
		self.session:send(surround.command(rec.id), meta)
		return "sent"
	end
	local why = speakers.gate(self.layout_fn(), rec)
	if why then
		self:_info("SET_SURROUND_MODE refused: " .. rec.name .. " needs " .. why)
		self.refuse_fn(rec.name .. ": needs " .. why)
		return "refused"
	end
	if surround.PICKS_DECODER[rec.wire] then
		-- Auto makes the receiver report the decoder it picks, not the mode's name (stage 3 review M1): no echo
		-- to wait for.
		self.session:send(surround.command(rec.id), meta)
	else
		self.session:set(surround.command(rec.id), meta, "main.surround", surround.echo(rec))
	end
	return "sent"
end

-- PULSE_SUR_UP cycles through the presets (21_receiver_proxy_commands _35): the receiver's next mode.
HANDLERS.PULSE_SUR_UP = function(self)
	self.session:send(surround.NEXT, { kind = "set", key = "MS", name = "Surround mode" })
	return "sent"
end

HANDLERS.SET_BASS_LEVEL = function(self, _, params)
	local level = tonumber(param(params, "LEVEL", "BASSLEVEL"))
	if level == nil then
		self:_info("SET_BASS_LEVEL refused: no level")
		return "refused"
	end
	self:_set_level(TONES.BASS, level)
	return "sent"
end

HANDLERS.SET_TREBLE_LEVEL = function(self, _, params)
	local level = tonumber(param(params, "LEVEL", "TREBLELEVEL"))
	if level == nil then
		self:_info("SET_TREBLE_LEVEL refused: no level")
		return "refused"
	end
	self:_set_level(TONES.TREBLE, level)
	return "sent"
end

-- A pulse is one step. START_* does the same step once and STOP_* nothing: 13 steps are not worth a ramp.
for tone, t in pairs(TONES) do
	for dirname, dir in pairs({ UP = 1, DOWN = -1 }) do
		local step = function(self)
			return self:_pulse(t, dir)
		end
		HANDLERS["PULSE_" .. tone .. "_" .. dirname] = step
		HANDLERS["START_" .. tone .. "_" .. dirname] = step
		HANDLERS["STOP_" .. tone .. "_" .. dirname] = function()
			return "ignored"
		end
	end
end

-- From ReceivedFromProxy. nil: not a sound command; else "sent", "ignored" or "refused".
function Sound:command(cmd, params)
	local handler = HANDLERS[cmd]
	if not handler then
		return nil
	end
	if self.stopped then
		return "ignored"
	end
	if cmd:sub(1, 5) == "STOP_" then
		return handler(self, cmd, params)
	end
	if not is_main(params) then
		self:_info(cmd .. " ignored: surround and tone are on the main zone only")
		return "ignored"
	end
	if not self:_connected() then
		self:_info(cmd .. " not sent: the receiver is not connected")
		return "ignored"
	end
	return handler(self, cmd, params)
end

-- ---------------------------------------------------------------------
-- notifications (D3: only what the receiver said)

function Sound:_notify_surround()
	local text = self.session:state():get("main.surround")
	if text == nil then
		return
	end
	local mode = surround.resolve(text)
	if not mode then
		self:_debug("surround mode " .. tostring(text) .. " is not in the list: no notification")
		return
	end
	local entry = surround.navigator_entry(mode) -- SM7: an id the Navigator's list holds (#57 review M1)
	if not entry then
		self:_debug("surround mode " .. tostring(text) .. " has no Navigator entry: no notification")
		return
	end
	self:_notify("SURROUND_MODE_CHANGED", { SURROUND_MODE = entry.id })
end

function Sound:_notify_tone(t)
	local db = self.session:state():get("settings." .. t.key)
	if type(db) ~= "number" then
		return
	end
	self:_notify(t.changed, { LEVEL = M.CENTER + db })
end

-- Session hook: a state change outside the silent connect read.
function Sound:on_change(path, _)
	if self.stopped then
		return
	end
	if path == "main.surround" then
		self:_notify_surround()
	elseif path == "settings.BAS" then
		self:_notify_tone(TONES.BASS)
	elseif path == "settings.TRE" then
		self:_notify_tone(TONES.TREBLE)
	end
end

-- Session hook: the connect read is over; tell the proxy everything once (K30).
function Sound:on_probe_done()
	if not self:_connected() then
		return
	end
	self:_notify_surround()
	self:_notify_tone(TONES.BASS)
	self:_notify_tone(TONES.TREBLE)
end

function Sound:stop()
	self.tgt = {}
	self.stopped = true
end

return M
