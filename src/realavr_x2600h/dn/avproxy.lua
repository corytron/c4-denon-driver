-- RealAVR: the receiver proxy (binding 5001): Control4 commands to the receiver, notifications from it.
-- Copyright 2026 Cory Fair. Apache-2.0.
--
-- Contract: docs/stage2-design.md section 4; docs/design.md D3, D4, D13, D14, D22, D24.
-- Proxy protocol: docs-driverworks-proxyprotocol 21_receiver_proxy_commands (_3 CONNECT_OUTPUT,
-- _5 DISCONNECT_OUTPUT, _44 SET_INPUT, _49 SET_VOLUME_LEVEL, _36/_37 pulses, _63/_64 starts,
-- _77/_78 stops, _12-_14 mute, _25/_26 OFF/ON) and 20_receiver_protocol_notifications (_4, _6, _7,
-- _8, _10); best practice 116/_1 (Control4 drives pathing; notifications come from the device).
--
-- How the proxy takes notifications (lessons from our VIZIO driver's vz.tvproxy, on hardware):
--   * every notification goes out with a params table, even an empty one (ON, OFF);
--   * parameter names are upper case (LEVEL, OUTPUT, INPUT, MUTE), and MUTE is "True"/"False";
--   * a notification is sent only from what the receiver said (D3), never as the echo of a command.
-- Director's parameter names are matched without regard to case or separators, because the pages
-- name them differently ("Output Binding ID", OutputBindingID, OUTPUT).
--
-- Additions to the contract, each for a real receiver (stated in the hand-back):
--   * Boot wait (R5, K15): a set for a zone that is not reported on (SET_INPUT, SET_VOLUME_LEVEL,
--     MUTE_ON/OFF) is held, newest of each kind, until the receiver reports that zone on, at most
--     HOLD_MS; a receiver coming out of standby ignores everything until its boot ends, so a
--     SET_INPUT sent behind ZMON would be lost. DISCONNECT_OUTPUT, link loss and stop() drop it.
--   * D13 marks the ON as retried instead of forgetting it, so the I4 window stays open.
--   * D22 also holds back PWSTANDBY while our own ON for the other zone is still unanswered (K17).
--   * The NET/Bluetooth memory (`last`) is forgotten on link loss and when the receiver reports
--     another input that no rule reselects (R37).

local volume = require("dn.volume")
local inputs = require("dn.inputs")

local M = {}

M.BINDING = 5001
M.OWN_ON_MS = 15000 -- D13 retry and I4 reselect window
M.RAMP_MS = 250 -- the default of the Volume Ramp Rate (ms) property; matches throttled_vol_ms_rate
M.RAMP_MIN_MS = 50
M.RAMP_MAX_RATE_MS = 500
M.ENFORCE_MS = 2000 -- D14: at most one enforcement per 2 s
M.HOLD_MS = 15000 -- the boot wait: how long a held set waits for its zone
-- A ramp whose STOP never comes ends here (#15 review). A written departure from Denon's driver, which ramps
-- until STOP: a lost STOP must not run the volume to the cap. 30 s covers a long hold (PF8, #52).
M.RAMP_MAX_MS = 30000
M.TARGET_MS = 5000 -- a volume target counts while its echo may still come (D17)

local ZONES = {
	[0] = {
		name = "main", output = 4000, on = "ZMON", off = "ZMOFF", power_name = "Main Power",
		volume = "MV", mute_on = "MUON", mute_off = "MUOFF",
	},
	[1] = {
		name = "zone2", output = 4001, on = "Z2ON", off = "Z2OFF", power_name = "Zone 2 Power",
		volume = "Z2", mute_on = "Z2MUON", mute_off = "Z2MUOFF",
	},
}

local ZONE_BY_NAME = { main = 0, zone2 = 1 }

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

-- stage2-design section 1: z = OUTPUT % 1000; missing or other values mean main.
local function zone_of(params)
	local out = tonumber(param(params, "OUTPUT", "OUTPUTBINDINGID"))
	if out and out % 1000 == 1 then
		return 1
	end
	return 0
end

-- R37: the receiver may report Bluetooth as NET.
local function expected_input(source)
	if source.code == "BT" then
		return { "BT", "NET" }
	end
	return source.code
end

local function matches(code, source)
	return code == source.code or (source.code == "BT" and code == "NET")
end

local Proxy = {}
Proxy.__index = Proxy

-- avproxy.new(deps, session, notify, props): notify(binding, command, params) is C4:SendToProxy;
-- props() returns {max_db, enforce_max, step_main, step_z2, ramp_ms, standby_all_off}, read on every use.
function M.new(deps, session, notify, props)
	local self = setmetatable({
		deps = deps,
		session = session,
		notify_fn = notify,
		props_fn = props,
		stopped = false,
		own_on = {}, -- z -> {at, retried, reselected, input_ok, seen_on}
		own_off = {}, -- z -> true while our OFF is unanswered
		last = {}, -- z -> the source the driver last selected
		tgt = {}, -- z -> {half, at}: the last volume asked for
		asked = {}, -- z -> half: the last volume sent to the queue, kept after its echo (#18)
		waiting = {}, -- z -> true while the last level asked is still in the queue (FU8)
		asked_ramp = {}, -- z -> true when the last asked level was a ramp step or an enforced cap (FU5 never re-sends one)
		asked_at = {}, -- z -> when that volume was queued (FU5: only a level asked since our ON is sent again)
		ramps = {}, -- z -> {dir, timer}
		holds = {}, -- z -> {input, level, mute, timer}
		last_enforce = nil,
	}, Proxy)
	return self
end

-- ---------------------------------------------------------------------
-- helpers

function Proxy:_now()
	return self.deps.now()
end

function Proxy:_info(msg)
	self.deps.log.info("proxy: " .. msg)
end

function Proxy:_debug(msg)
	self.deps.log.debug("proxy: " .. msg)
end

function Proxy:_props()
	local p = (self.props_fn and self.props_fn()) or {}
	return {
		max_db = tonumber(p.max_db) or 0,
		enforce_max = p.enforce_max ~= false,
		step_main = tonumber(p.step_main) or 0.5,
		step_z2 = tonumber(p.step_z2) or 1,
		ramp_ms = math.max(M.RAMP_MIN_MS, math.min(M.RAMP_MAX_RATE_MS, tonumber(p.ramp_ms) or M.RAMP_MS)),
		standby_all_off = p.standby_all_off == true,
	}
end

function Proxy:_state()
	return self.session:state()
end

function Proxy:_get(z, field)
	return self:_state():get(ZONES[z].name .. "." .. field)
end

function Proxy:_connected()
	return not self.stopped and self.session:link_state() == "connected"
end

function Proxy:_notify(command, params)
	if self.stopped then
		return
	end
	self.notify_fn(M.BINDING, command, params or {})
end

-- D14: main is limited by the property and the receiver's MVMAX; Zone 2 by the property (R21).
function Proxy:_cap(z)
	local mvmax
	if z == 0 then
		mvmax = self:_state():get("main.volume_max")
	end
	return volume.cap_half(self:_props().max_db, mvmax)
end

function Proxy:_zone_on(z)
	return self:_get(z, "power") == "on"
end

function Proxy:_on_pending(z)
	local rec = self.own_on[z]
	return rec ~= nil and not rec.seen_on and self:_now() - rec.at < M.OWN_ON_MS
end

-- ---------------------------------------------------------------------
-- sends (every one through session:set, so D17 tracks its echo)

function Proxy:_send_power_on(z)
	local Z = ZONES[z]
	self.session:set(Z.on, { kind = "power", key = "P" .. z, name = Z.power_name }, Z.name .. ".power", "on")
end

function Proxy:_select(z, source)
	local Z = ZONES[z]
	self.session:set(inputs.command(z, source), { kind = "input", key = "SI" .. z, name = "Input" },
		Z.name .. ".input", expected_input(source))
end

function Proxy:_set_volume(z, half)
	local Z = ZONES[z]
	if z == 1 then
		-- Zone 2 takes whole dB only (`Z2<nn>`, inventory section 5): round to an even half-step.
		half = 2 * math.floor(half / 2 + 0.5)
		local cap = self:_cap(z)
		if half > cap then
			half = cap - cap % 2
		end
	end
	-- FU8: `waiting` is true from the push until the queue writes the level (meta.on_sent), so a ramp tick can
	-- tell that its last level has not gone out yet. A level replaced in the queue brings its own on_sent.
	self.waiting[z] = true
	self.session:set(Z.volume .. volume.text(half), {
		kind = "volume", key = "V" .. z, name = "Volume",
		on_sent = function()
			self.waiting[z] = nil
		end,
	}, Z.name .. ".volume", volume.from_half(half))
	self.tgt[z] = { half = half, at = self:_now() }
	self.asked[z] = half
	self.asked_at[z] = self:_now()
	self.asked_ramp[z] = nil
end

function Proxy:_set_mute(z, on)
	local Z = ZONES[z]
	self.session:set(on and Z.mute_on or Z.mute_off, { kind = "set", key = "M" .. z, name = "Mute" },
		Z.name .. ".mute", on)
end

-- PF9 (#53): after our own ON for a zone is echoed, read what the zone holds. Background reads, one key
-- per zone and command, so a repeated ON queues each only once.
local AFTER_ON = {
	[0] = { "ZM?", "SI?", "MV?", "MU?" },
	[1] = { "Z2?", "Z2MU?" },
}

function Proxy:_read_after_on(z)
	if not self:_connected() then
		return
	end
	for _, q in ipairs(AFTER_ON[z]) do
		if not self.session:queued("probe:" .. q) then -- the receiver's full read already asks it
			self.session:send(q, { kind = "query", key = "afteron:" .. z .. ":" .. q, low = true })
		end
	end
end

-- ---------------------------------------------------------------------
-- the boot wait: sets for a zone that is not on yet

function Proxy:_hold(z)
	local h = self.holds[z]
	if not h then
		h = { since = self:_now() } -- since: the first held ask, the oldest a released level can be (FU5)
		self.holds[z] = h
		self:_arm_hold(z)
	end
	return h
end

-- Armed once, at the first held command: nothing extends it, so a held command goes out at
-- most HOLD_MS after it was asked (§4.4; #15, avrsim R3).
function Proxy:_arm_hold(z)
	local h = self.holds[z]
	h.timer = self.deps.after(M.HOLD_MS, function()
		if self.holds[z] == h then
			h.timer = nil
			-- a zone reported on during the silent connect read (#15, avrsim R7)
			if self:_zone_on(z) then
				self:_release_hold(z)
			else
				self:_drop_hold(z, "zone not reported on in time")
			end
		end
	end)
end

function Proxy:_drop_hold(z, why)
	local h = self.holds[z]
	if not h then
		return
	end
	self.holds[z] = nil
	if h.timer then
		h.timer:cancel()
	end
	self:_info("dropped held commands for " .. ZONES[z].name .. ": " .. why)
end

function Proxy:_release_hold(z)
	local h = self.holds[z]
	if not h then
		return
	end
	self.holds[z] = nil
	if h.timer then
		h.timer:cancel()
	end
	if not self:_connected() then
		return
	end
	if h.input then
		self:_select(z, h.input)
	end
	if h.level then
		self:_set_volume(z, volume.level_to_half(h.level, self:_cap(z)))
		self.asked_at[z] = h.since -- FU5: the level is as old as the user's ask, not the release
	elseif h.half and self:_now() - (h.half_at or 0) <= M.HOLD_MS then
		-- FU5: like any held set, never later than HOLD_MS after the user asked (avrsim B7), and only when the
		-- receiver does not already report that level (it may have taken it while the zone was off)
		local half = math.min(h.half, self:_cap(z))
		if self.session:state():get(ZONES[z].name .. ".volume") ~= volume.from_half(half) then
			self:_set_volume(z, half)
		end
	end
	if h.mute ~= nil then
		self:_set_mute(z, h.mute)
	end
end

-- A command sent directly is newer than the same one held: the hold must not overwrite it
-- when it is released (a zone reported on during the silent connect read; #15, avrsim R1).
function Proxy:_unhold(z, field)
	local h = self.holds[z]
	if h then
		h[field] = nil
		if field == "level" then
			h.half = nil -- FU5: a newer level replaces the one the retry would send again
		end
	end
end

-- ---------------------------------------------------------------------
-- volume steps and ramps

-- The base of a step: the last value asked for while its echo may still come, else the state.
function Proxy:_base(z)
	local t = self.tgt[z]
	if t and self:_now() - t.at < M.TARGET_MS then
		return t.half
	end
	local v = self:_get(z, "volume")
	if v == nil then
		return nil
	end
	return volume.to_half(v)
end

-- One step in direction dir: the new half-step, or nil and the reason nothing was sent. A ramp tick
-- (`ramp` true) takes a bigger step at low volume (volume.ramp_factor, #52); a tap never does.
function Proxy:_step(z, dir, ramp)
	if not self:_zone_on(z) then
		return nil, "zone not on"
	end
	local base = self:_base(z)
	if base == nil then
		return nil, "volume unknown"
	end
	local p = self:_props()
	local step_db = z == 0 and p.step_main or p.step_z2
	local cap = self:_cap(z)
	if ramp then
		step_db = step_db * volume.ramp_factor(base, step_db)
	end
	local new = volume.step(base, step_db, dir, cap)
	if (new - base) * dir <= 0 then
		return nil, "at the limit"
	end
	self:_unhold(z, "level")
	self:_set_volume(z, new)
	self.asked_ramp[z] = ramp and true or nil -- FU5: a ramp step is not a level the user asked for
	return new
end

function Proxy:_stop_ramp(z)
	local r = self.ramps[z]
	if r then
		self.ramps[z] = nil
		if r.timer then
			r.timer:cancel()
		end
	end
end

function Proxy:_start_ramp(z, dir)
	self:_stop_ramp(z)
	local r = { dir = dir, started = self:_now() }
	self.ramps[z] = r
	local function tick()
		r.timer = nil
		if self.ramps[z] ~= r then
			return
		end
		if not self:_connected() or self:_now() - r.started >= M.RAMP_MAX_MS then
			self:_stop_ramp(z)
			return
		end
		-- FU8: with Command Spacing longer than the ramp rate the last level may still wait in the queue; a
		-- new one would only run the target ahead of the wire, so this tick passes.
		if self.waiting[z] then
			r.timer = self.deps.after(self:_props().ramp_ms, tick)
			return
		end
		local new = self:_step(z, dir, true)
		if new == nil or (dir > 0 and new >= self:_cap(z)) or (dir < 0 and new <= 0) then
			self:_stop_ramp(z)
			return
		end
		r.timer = self.deps.after(self:_props().ramp_ms, tick)
	end
	tick()
	return self.ramps[z] and "ramping" or "ramp ended"
end

-- ---------------------------------------------------------------------
-- commands from ReceivedFromProxy

local HANDLERS = {}

HANDLERS.CONNECT_OUTPUT = function(self, _, params)
	local z = zone_of(params)
	if self:_zone_on(z) and not self.own_off[z] then
		return "already on"
	end
	if self:_on_pending(z) then
		return "on pending"
	end
	-- A standby still waiting from a room off just before must not follow this ON (#15 review).
	self.session:drop("PW")
	self:_send_power_on(z)
	local h = self.holds[z]
	self.own_on[z] = { at = self:_now(), input_ok = h ~= nil and h.input ~= nil }
	self.own_off[z] = nil
	return "sent"
end

HANDLERS.DISCONNECT_OUTPUT = function(self, _, params)
	-- Only an audio output switches zone power: a video path torn down alone (Watch, then
	-- Listen) must not turn the zone off (#15 review; the stock driver does turn it off).
	local out = tonumber(param(params, "OUTPUT", "OUTPUTBINDINGID"))
	if out and out >= 2000 and out < 3000 then
		return "video output only"
	end
	local z = zone_of(params)
	local Z = ZONES[z]
	self:_stop_ramp(z)
	self:_drop_hold(z, "zone turned off")
	self.own_on[z] = nil
	-- what still waits for this zone would go out after its OFF (#15, avrsim R2)
	self.session:drop("SI" .. z)
	self.session:drop("V" .. z)
	self.waiting[z] = nil
	self.session:drop("M" .. z)
	for _, q in ipairs(AFTER_ON[z]) do
		self.session:drop("afteron:" .. z .. ":" .. q)
	end
	self.session:set(Z.off, { kind = "power", key = "P" .. z, name = Z.power_name }, Z.name .. ".power", "off")
	self.own_off[z] = true
	if self:_props().standby_all_off then
		local other = 1 - z
		local power = self:_get(other, "power")
		if power == "off" and not self:_on_pending(other) then
			-- D22; never while the other zone is on or not yet known (K17; #15, avrsim R8)
			self.session:send("PWSTANDBY", { kind = "power", key = "PW" })
			return "sent, standby"
		end
	end
	return "sent"
end

HANDLERS.SET_INPUT = function(self, _, params)
	local id = param(params, "INPUT", "INPUTBINDINGID")
	local source = inputs.by_binding(id)
	if not source then
		self:_info("SET_INPUT: unknown input id " .. tostring(id))
		return "unknown input"
	end
	local z = zone_of(params)
	self.last[z] = source
	if self.own_on[z] then
		self.own_on[z].input_ok = true -- asked after or with that ON (I4)
	end
	if not self:_zone_on(z) then
		self:_hold(z).input = source
		self:_debug("SET_INPUT " .. source.name .. " held until zone " .. z .. " is on")
		return "held"
	end
	self:_unhold(z, "input")
	self:_debug("SET_INPUT " .. source.name .. " on zone " .. z)
	self:_select(z, source)
	return "sent"
end

HANDLERS.SET_VOLUME_LEVEL = function(self, _, params)
	local level = tonumber(param(params, "LEVEL", "VOLUMELEVEL", "VOLUME"))
	if level == nil then
		self:_debug("SET_VOLUME_LEVEL without a level")
		return "no level"
	end
	local z = zone_of(params)
	if not self:_zone_on(z) then
		local h = self:_hold(z)
		h.level, h.half = level, nil
		return "held"
	end
	self:_unhold(z, "level")
	self:_set_volume(z, volume.level_to_half(level, self:_cap(z)))
	return "sent"
end

-- Programming's Set Volume (dB) (stage 3, #20): a level in half-steps, bounded by the cap like
-- SET_VOLUME_LEVEL. It is not held: a zone that is not on refuses it.
function Proxy:set_half(z, half)
	if self.stopped then
		return "stopped"
	end
	if not self:_connected() then
		self:_info("Set Volume not sent: the receiver is not connected")
		return "offline"
	end
	half = tonumber(half)
	if (z ~= 0 and z ~= 1) or half == nil then
		return "refused"
	end
	if not self:_zone_on(z) then
		self:_info("Set Volume not sent: the zone is not on")
		return "off"
	end
	self:_unhold(z, "level")
	self:_set_volume(z, math.max(0, math.min(math.floor(half + 0.5), self:_cap(z))))
	return "sent"
end

local function pulse(dir)
	return function(self, cmd, params)
		local z = zone_of(params)
		local new, why = self:_step(z, dir)
		if new == nil then
			self:_debug(cmd .. ": nothing sent, " .. why)
			return why
		end
		return "sent"
	end
end

HANDLERS.PULSE_VOL_UP = pulse(1)
HANDLERS.PULSE_VOL_DOWN = pulse(-1)

local function start(dir)
	return function(self, _, params)
		return self:_start_ramp(zone_of(params), dir)
	end
end

HANDLERS.START_VOL_UP = start(1)
HANDLERS.START_VOL_DOWN = start(-1)

local function stop(self, _, params)
	local z = zone_of(params)
	if self.ramps[z] then
		self:_stop_ramp(z)
	end
	-- FU8: a level of a ramp that never went out must not go out after STOP, even when the ramp already
	-- ended by itself (#67)
	if self.waiting[z] and self.asked_ramp[z] and self.session:drop("V" .. z) then
		self.waiting[z] = nil
		self.tgt[z], self.asked[z], self.asked_at[z] = nil, nil, nil
	end
	return "stopped"
end

HANDLERS.STOP_VOL_UP = stop
HANDLERS.STOP_VOL_DOWN = stop

local function mute(on)
	return function(self, _, params)
		local z = zone_of(params)
		if not self:_zone_on(z) then
			self:_hold(z).mute = on
			return "held"
		end
		self:_unhold(z, "mute")
		self:_set_mute(z, on)
		return "sent"
	end
end

-- FU4 (#39.2): Director asks after every watch. The DriverWorks pages do not describe the command, so the
-- answer is the output's mute notification again, from what the receiver reported; unknown sends nothing.
HANDLERS.GET_IS_MUTED = function(self, _, params)
	local z = zone_of(params)
	if self:_get(z, "mute") == nil then
		self:_debug("GET_IS_MUTED: the mute of " .. ZONES[z].name .. " is unknown, nothing sent")
		return "unknown"
	end
	self:_notify_mute(z)
	return "sent"
end

HANDLERS.MUTE_ON = mute(true)
HANDLERS.MUTE_OFF = mute(false)

HANDLERS.MUTE_TOGGLE = function(self, _, params)
	local z = zone_of(params)
	local m = self:_get(z, "mute")
	if m == nil then
		self:_info("MUTE_TOGGLE refused: the mute of " .. ZONES[z].name .. " is unknown")
		return "unknown"
	end
	if not self:_zone_on(z) then
		self:_info("MUTE_TOGGLE refused: " .. ZONES[z].name .. " is not on")
		return "zone not on"
	end
	self:_unhold(z, "mute")
	self:_set_mute(z, not m)
	return "sent"
end

-- PF10 (#55): the receiver proxy's navigation keys drive the receiver's on-screen menu, main zone only. They
-- go out as they are, with no echo wait (the menu state arrives as MNMEN). Digits, STAR and POUND have no
-- discrete command and stay out (the no-IR rule, D8).
local MENU_KEYS = {
	MENU = "MNMEN ON", RECALL = "MNRTN", CANCEL = "MNRTN", GUIDE = "MNOPT", INFO = "MNINF", ENTER = "MNENT",
	UP = "MNCUP", DOWN = "MNCDN", LEFT = "MNCLT", RIGHT = "MNCRT",
}

for key, wire in pairs(MENU_KEYS) do
	HANDLERS[key] = function(self)
		-- FU6 (#61 m1): one waiting entry per key, so a held key never builds a backlog
		self.session:send(wire, { kind = "menu", key = "K:" .. wire })
		return "sent"
	end
end

-- PF11 (#54): transport keys of HEOS Music (5003) and Bluetooth (5004), sent only while that source is the
-- main zone's input. The receiver reports Bluetooth as NET at times (R37), so a NET report counts for it
-- when the driver itself selected Bluetooth.
local TRANSPORT = {
	PLAY = "NS9A", PAUSE = "NS9B", STOP = "NS9C", SKIP_FWD = "NS9D", SKIP_REV = "NS9E",
}
local TRANSPORT_SOURCE = { [5003] = "NET", [5004] = "BT" }

function Proxy:_source_current(code)
	if not self:_zone_on(0) then
		return false
	end
	local reported = self:_get(0, "input")
	if reported == nil then
		return false
	end
	local source = inputs.resolve(reported, self.last[0])
	if source then
		return source.code == code
	end
	return reported == code -- a NET nobody selected is HEOS Music
end

function Proxy:_transport(binding, cmd)
	local wire = TRANSPORT[cmd]
	if not wire then
		self:_debug("binding " .. binding .. " " .. tostring(cmd) .. " ignored")
		return "ignored"
	end
	local code = TRANSPORT_SOURCE[binding]
	if not self:_source_current(code) then
		self:_info(cmd .. " on binding " .. binding .. " dropped: " .. code .. " is not the main zone's input")
		return "dropped"
	end
	if not self:_connected() then
		self:_info(cmd .. " not sent: the receiver is not connected")
		return "offline"
	end
	self.session:send(wire, { kind = "menu", key = "K:" .. wire }) -- FU6
	return "sent"
end

-- Commands that change nothing on the receiver run whatever the link does.
local LOCAL_ONLY = { STOP_VOL_UP = true, STOP_VOL_DOWN = true }

-- From ReceivedFromProxy. Returns what it did (for the log and the specs).
function Proxy:command(binding, cmd, params)
	binding = tonumber(binding)
	if self.stopped then
		return "stopped"
	end
	if TRANSPORT_SOURCE[binding] then
		return self:_transport(binding, cmd)
	end
	if binding ~= M.BINDING then
		self:_debug("binding " .. tostring(binding) .. " " .. tostring(cmd) .. " ignored (stage 2)")
		return "ignored"
	end
	if cmd == "ON" or cmd == "OFF" then
		self:_info(cmd .. " ignored: rooms power zones with CONNECT_OUTPUT and DISCONNECT_OUTPUT (D24)")
		return "ignored"
	end
	local handler = HANDLERS[cmd]
	if not handler then
		self:_debug("unhandled " .. tostring(cmd))
		return "unknown"
	end
	if cmd == "DISCONNECT_OUTPUT" and not self:_connected() then
		local z = zone_of(params)
		self:_stop_ramp(z)
		self:_drop_hold(z, "zone turned off")
		self.own_on[z] = nil
	end
	if not LOCAL_ONLY[cmd] and not self:_connected() then
		self:_info(cmd .. " not sent: the receiver is not connected")
		return "offline"
	end
	return handler(self, cmd, params)
end

-- ---------------------------------------------------------------------
-- notifications (D3: only what the receiver said)

function Proxy:_notify_volume(z)
	local v = self:_get(z, "volume")
	if v == nil then
		return
	end
	self:_notify("VOLUME_LEVEL_CHANGED", {
		LEVEL = volume.half_to_level(volume.to_half(v), self:_cap(z)),
		OUTPUT = ZONES[z].output,
	})
end

function Proxy:_notify_mute(z)
	local m = self:_get(z, "mute")
	if m == nil then
		return
	end
	self:_notify("MUTE_CHANGED", { MUTE = m and "True" or "False", OUTPUT = ZONES[z].output })
end

function Proxy:_notify_input(z)
	local code = self:_get(z, "input")
	if code == nil then
		return
	end
	local source = inputs.resolve(code, self.last[z])
	if not source then
		return
	end
	for _, p in ipairs(inputs.notifications(z, source)) do
		self:_notify("INPUT_OUTPUT_CHANGED", p)
	end
end

-- FU7 (#61 m2): the word for the receiver proxy from what the receiver reported. A unit in standby is OFF,
-- whatever a stale main.power says (it does not answer ZM?); otherwise the main zone's report decides.
function Proxy:_power_word()
	if self:_state():get("unit.power") == "standby" then
		return "off"
	end
	local power = self:_state():get("main.power")
	if power == "on" or power == "off" then
		return power
	end
	return nil
end

function Proxy:_notify_power()
	self.last_power = nil -- a full notification (the end of the connect read) always goes out
	local power = self:_power_word()
	if power == "on" then
		self.last_power = "on"
		self:_notify("ON", {})
	elseif power == "off" then
		self.last_power = "off"
		self:_notify("OFF", {})
	end
end

-- PF9 (#53): the whole unit's PW goes to the receiver proxy as well, as Denon's driver does: standby is OFF,
-- on is ON, with or without a ZM report of the main zone.
-- The same word twice in a row is sent once (PW on and ZM on arrive together on a power-on).
function Proxy:_proxy_power(word)
	if self.last_power == word then
		return
	end
	self.last_power = word
	self:_notify(word == "on" and "ON" or "OFF", {})
end

function Proxy:_unit_power_changed(value)
	if value == "standby" then
		self:_proxy_power("off")
	elseif value == "on" then
		-- FU7: a wake that left the main zone off (Zone 2 only) is not ON for the receiver proxy
		if self:_get(0, "power") ~= "off" then
			self:_proxy_power("on")
		end
	end
end

function Proxy:_power_changed(z, value)
	-- only an OFF answers our OFF: a late report of an earlier ON must not (#15, avrsim R9)
	if value == "off" then
		self.own_off[z] = nil
	end
	local rec = self.own_on[z]
	if value == "on" then
		local first = rec ~= nil and not rec.seen_on
		if rec then
			rec.seen_on = true
		end
		self:_release_hold(z)
		if first then
			self:_read_after_on(z) -- PF9
		end
	elseif value == "off" then
		self:_stop_ramp(z)
		-- D13: one retry of our own ON when the receiver reports the zone off within 15 s.
		if rec and not rec.retried and self:_now() - rec.at < M.OWN_ON_MS and self:_connected() then
			rec.retried = true
			rec.seen_on = false
			self:_info(ZONES[z].name .. " reported off after our ON: sending it once more (D13)")
			-- a level still queued would go to the off zone and then again by FU5 (#66 review M1)
			self.session:drop("V" .. z)
			self.waiting[z] = nil
			self:_send_power_on(z)
			-- FU5: the level asked since our ON waits for the zone to report on, like any set for a zone
			-- that is not on; it was lost with the zone
			local asked = self.asked[z]
			if asked and not self.asked_ramp[z] and self.asked_at[z] >= rec.at then
				local h = self:_hold(z)
				if h.level == nil then
					h.half, h.half_at = asked, self.asked_at[z]
				end
			end
		end
	end
	if z == 0 then
		local power = self:_power_word()
		if power then
			self:_proxy_power(power)
		end
	end
end

function Proxy:_input_changed(z, code)
	local last = self.last[z]
	if last and not matches(code, last) then
		local rec = self.own_on[z]
		if rec and rec.input_ok and not rec.reselected and self:_now() - rec.at < M.OWN_ON_MS
			and self:_connected() then
			-- I4: the receiver came up on another input after our ON: select ours once more.
			rec.reselected = true
			self:_info(ZONES[z].name .. " came up on " .. tostring(code) .. ": selecting " .. last.code .. " again (I4)")
			self:_notify_input(z)
			self:_select(z, last)
			return
		end
		self.last[z] = nil -- a choice made elsewhere (R37)
	end
	self:_notify_input(z)
end

function Proxy:_volume_changed(z, v)
	local t = self.tgt[z]
	if t and volume.to_half(v) == t.half then
		self.tgt[z] = nil
	end
	self:_notify_volume(z)
	if z == 0 then
		self:_enforce()
	end
end

-- D14: main above the cap gets the cap, at most once per ENFORCE_MS.
function Proxy:_enforce()
	if not self:_props().enforce_max or not self:_connected() then
		return
	end
	local v = self:_get(0, "volume")
	if v == nil then
		return
	end
	local cap = self:_cap(0)
	if volume.to_half(v) <= cap then
		return
	end
	local now = self:_now()
	if self.last_enforce and now - self.last_enforce < M.ENFORCE_MS then
		self:_debug("volume above the cap again within 2 s: not enforced")
		return
	end
	self.last_enforce = now
	self:_info("volume " .. tostring(v) .. " is above the cap " .. volume.from_half(cap) .. ": sending the cap (D14)")
	self:_set_volume(0, cap)
	self.asked_ramp[0] = true -- FU5: the cap the driver enforces is not a level the user asked for
end

-- From OnPropertyChanged of Max Volume (dB) and Enforce Max Volume (#15, avrsim R4, R5): the
-- levels the rooms show depend on the cap, a volume still waiting must not go above the new
-- one, and main above it is enforced.
function Proxy:refresh()
	if not self:_connected() then
		return
	end
	for z = 0, 1 do
		-- The last level queued, not the target: an echo of an earlier identical write clears the
		-- target while the later one still waits (#18, avrsim).
		local asked = self.asked[z]
		local cap = self:_cap(z)
		if asked and asked > cap and self.session:drop("V" .. z) then
			self:_set_volume(z, cap)
			self.asked_ramp[z] = true -- FU5: not a user's level
		end
		self:_notify_volume(z)
	end
	self:_enforce()
end

-- Session hook: a state change outside the silent connect read.
function Proxy:on_change(path, value)
	if self.stopped or type(path) ~= "string" then
		return
	end
	if path == "unit.power" then
		self:_unit_power_changed(value)
		return
	end
	local zname, field = path:match("^(%w+)%.([%w_]+)$")
	local z = ZONE_BY_NAME[zname]
	if z == nil then
		return
	end
	if field == "power" then
		self:_power_changed(z, value)
	elseif field == "volume" then
		self:_volume_changed(z, value)
	elseif field == "mute" then
		self:_notify_mute(z)
	elseif field == "input" then
		self:_input_changed(z, value)
	elseif field == "volume_max" and z == 0 then
		self:_notify_volume(0)
	end
end

-- Session hook: the connect read is over; tell the proxy everything once (K30).
function Proxy:on_probe_done()
	if not self:_connected() then
		return
	end
	self:_notify_power()
	for z = 0, 1 do
		self:_notify_input(z)
		self:_notify_volume(z)
		self:_notify_mute(z)
	end
	-- a zone that came on during the silent read releases what it held
	for z = 0, 1 do
		if self.holds[z] and self:_zone_on(z) then
			self:_release_hold(z)
		end
	end
end

function Proxy:_forget()
	for z = 0, 1 do
		self:_stop_ramp(z)
		local h = self.holds[z]
		if h then
			self.holds[z] = nil
			if h.timer then
				h.timer:cancel()
			end
		end
		self.own_on[z] = nil
		self.own_off[z] = nil
		self.tgt[z], self.asked[z], self.asked_at[z] = nil, nil, nil
		self.waiting[z] = nil
		self.last[z] = nil
	end
	self.last_power = nil
end

-- Session hook: the link state ("connected", "lost", ...).
function Proxy:on_connection(state)
	if state ~= "connected" then
		self:_forget()
	end
end

function Proxy:stop()
	self:_forget()
	self.stopped = true
end

return M
