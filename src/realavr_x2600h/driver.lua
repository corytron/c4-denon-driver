-- RealAVR for Denon AVR-X2600H: driver entry points.
-- Copyright 2026 Cory Fair. Apache-2.0 (see LICENSE).
--
-- Stage 1 (#9): the receiver session (docs/session-design.md). Stage 2 (#15): the
-- receiver proxy, power, volume and inputs (docs/stage2-design.md). Stage 3 (#20): surround,
-- tone, the tuner and the Programming surface (docs/stage3-design.md). #28: on-screen displays
-- through the receiver's Web Setup (docs/osd-design.md). #57: the surround lists and the speaker layout
-- that gates them (docs/surround-design.md).

local log = require("dn.log")
local runtime = require("dn.runtime")
local session_mod = require("dn.session")
local avproxy_mod = require("dn.avproxy")
local sound_mod = require("dn.sound")
local tuner_mod = require("dn.tuner")
local programming_mod = require("dn.programming")
local identity_mod = require("dn.identity")
local ambient_mod = require("dn.ambient")
local websetup_mod = require("dn.websetup")
local osd_mod = require("dn.osd")
local speakers_mod = require("dn.speakers")

local session, avproxy, sound, tuner
local programming -- lives for the driver's whole life; it reaches the session through functions
local identity -- also for the whole life (stage3b-design 2)
local osd -- the on-screen displays (#28, docs/osd-design.md), whole life
local speakers -- the speaker layout read from the Web Setup, and the surround modes it gates (#57), whole life
local ambient -- the panel follows the room's light (#25, docs/ambient-panel-design.md), whole life too

-- Stage 3b (#21): while a different receiver answers, the driver reads but controls nothing.
local function blocked(what)
	if identity and identity:blocked() then
		log.info("refused " .. tostring(what) .. ": " .. identity:why())
		return true
	end
	return false
end

local RECEIVER_BINDING, TUNER_BINDING = 5001, 5002

-- What dn.programming routes to (stage3-design 4.2): each target takes (cmd, params).
local function targets()
	if not avproxy then
		return nil
	end
	local av = avproxy
	return {
		avproxy = {
			command = function(_, cmd, params)
				return av:command(RECEIVER_BINDING, cmd, params)
			end,
			set_half = function(_, z, half)
				return av:set_half(z, half)
			end,
		},
		sound = sound,
		tuner = tuner,
		osd = osd,
	}
end

local function on_off(name, default)
	local v = Properties[name]
	if v == nil then
		return default
	end
	return v == "On"
end

-- Read fresh on every use (docs/stage2-design.md section 4).
local function proxy_props()
	return {
		max_db = tonumber(Properties["Max Volume (dB)"]) or 0,
		enforce_max = on_off("Enforce Max Volume", true),
		step_main = tonumber(Properties["Volume Step Main (dB)"]) or 0.5, -- #52, PF8: Denon's default
		ramp_ms = tonumber(Properties["Volume Ramp Rate (ms)"]) or 250, -- #52, PF8
		step_z2 = tonumber(Properties["Volume Step Zone 2 (dB)"]) or 1,
		standby_all_off = on_off("Standby When All Zones Are Off", false),
	}
end

local function stop_session()
	for _, m in ipairs({ avproxy, sound, tuner }) do
		m:stop()
	end
	avproxy, sound, tuner = nil, nil, nil
	if session then
		session:stop()
		session = nil
	end
end

local function version()
	return C4:GetDriverConfigInfo("version") or ""
end

local function num_property(name, default)
	return tonumber(Properties[name]) or default
end

-- Last Refused: what the receiver or the driver refused, and when.
local function last_refused(name)
	C4:UpdateProperty("Last Refused", name .. " at " .. os.date("%Y-%m-%d %H:%M:%S"))
end

local function start_session()
	stop_session()
	local deps = runtime.deps()
	local hooks = {}
	session = session_mod.new(deps, runtime.net(), hooks, {
		spacing_ms = num_property("Command Spacing (ms)", 250),
		input_pause_ms = num_property("Input Change Pause (ms)", 1250),
		power_pause_ms = num_property("Power On Pause (ms)", 4000),
	})
	local function notify(binding, command, params)
		C4:SendToProxy(binding, command, params)
	end
	avproxy = avproxy_mod.new(deps, session, notify, proxy_props)
	sound = sound_mod.new(deps, session, notify, {
		layout = function()
			return speakers and speakers:layout() or nil
		end,
		refuse = last_refused,
	})
	tuner = tuner_mod.new(deps, session, notify)
	local proxy, snd, tun = avproxy, sound, tuner
	hooks.on_connection = function(label, state)
		C4:UpdateProperty("Connection", label)
		log.info("connection: " .. label)
		if identity then
			identity:on_link(state)
		end
		proxy:on_connection(state)
		if speakers then
			speakers:on_connection(state)
		end
	end
	hooks.on_identity = function(path, value)
		if identity then
			identity:on_change(path, value)
		end
	end
	hooks.on_change = function(path, value)
		log.debug("state " .. tostring(path) .. " = " .. tostring(value))
		proxy:on_change(path, value)
		snd:on_change(path, value)
		tun:on_change(path, value)
		if ambient then
			ambient:on_change(path, value)
		end
		if osd then
			osd:on_change(path, value)
		end
		if speakers then
			speakers:on_change(path, value)
		end
		if programming then
			programming:on_change(path, value)
		end
	end
	hooks.on_refused = last_refused
	hooks.on_probe_done = function()
		if session and session:is_stopped() then
			return -- stop() ends the read: nothing may be sent while the session goes down (#67)
		end
		-- identity first: the held power-on sets below must not reach a different receiver (#24 review)
		if identity then
			identity:on_probe_done()
		end
		proxy:on_probe_done()
		snd:on_probe_done()
		tun:on_probe_done()
		if ambient then
			ambient:on_probe_done()
		end
		if programming then
			programming:on_probe_done()
		end
		if osd then
			osd:on_probe_done()
		end
		if speakers then
			speakers:on_probe_done()
		end
	end
	session:start()
end

-- #45, PF13: Debug Mode turns itself Off after 90 minutes, as Denon's driver does. UpdateProperty does not
-- call OnPropertyChanged, so the log is switched here too.
local DEBUG_OFF_MS = 90 * 60 * 1000
local debug_timer

local function apply_debug()
	local on = Properties["Debug Mode"] == "On"
	log.set_debug(on)
	if debug_timer then
		debug_timer.cancel()
		debug_timer = nil
	end
	if on then
		debug_timer = runtime.deps().after(DEBUG_OFF_MS, function()
			debug_timer = nil
			C4:UpdateProperty("Debug Mode", "Off")
			log.set_debug(false)
		end)
	end
end

function OnDriverInit()
	apply_debug()
	programming = programming_mod.new(runtime.deps(), function()
		return session
	end, targets, runtime.variables())
	programming:init()
	identity = identity_mod.new(runtime.deps(), runtime.store(), function(status, model, serial, firmware)
		C4:UpdateProperty("Receiver Identity", status)
		C4:UpdateProperty("Model", model)
		C4:UpdateProperty("Serial Number", serial)
		C4:UpdateProperty("Firmware", firmware)
	end)
	ambient = ambient_mod.new(runtime.deps(), {
		session = function()
			return session
		end,
		blocked = function()
			return identity ~= nil and identity:blocked()
		end,
		store = runtime.store(),
		show = function(status)
			C4:UpdateProperty("Room Light", status)
		end,
		-- API 32_serial_network_device/_4-GetBoundProviderDevice.md; 9_helper/_1-bind.md, _19-unbind.md
		bound_provider = function()
			return C4:GetBoundProviderDevice(C4:GetDeviceID(), ambient_mod.BINDING)
		end,
		bind = function(provider, output)
			C4:Bind(provider, output, C4:GetDeviceID(), ambient_mod.BINDING, ambient_mod.CLASS)
		end,
		unbind = function()
			C4:Unbind(C4:GetDeviceID(), ambient_mod.BINDING)
		end,
		enabled = function()
			return Properties["Panel Follows Room Light"] == "On"
		end,
	})
	-- one Web Setup client for the on-screen displays and the speaker layout: their requests go one at a time
	local web = websetup_mod.new(runtime.deps(), runtime.web())
	speakers = speakers_mod.new(runtime.deps(), {
		web = web,
		session = function()
			return session
		end,
		blocked = function()
			return identity ~= nil and identity:blocked()
		end,
		show = function(text)
			C4:UpdateProperty("Speaker Layout", text)
		end,
	})
	osd = osd_mod.new(runtime.deps(), {
		web = web,
		config = function()
			return osd_mod.config(Properties)
		end,
		session = function()
			return session
		end,
		blocked = function()
			return identity ~= nil and identity:blocked()
		end,
		show = function(status)
			C4:UpdateProperty("On-Screen Display", status)
		end,
		-- OS10: the value goes into the session's state, so the Programming variable reads it from there
		publish = function(key, label)
			if not session then
				return
			end
			local changed, path = session:state():apply({ kind = "osd", key = key, value = label })
			if changed and programming then
				programming:on_local(path)
			end
		end,
	})
	-- API 7_event/_5.5-RegisterSystemEvent.md, event 78 OnSDDPDeviceStatus: a device came or went on SDDP.
	-- Device 0 is the documented "all devices" (7_event/_1-RegisteringforSystemEvents.md); a stranger's event
	-- costs at most one connect attempt per SDDP_RETRY_MS, and only while the link is down.
	local ev = (C4SystemEvents and C4SystemEvents["OnSDDPDeviceStatus"]) or 78
	C4:RegisterSystemEvent(ev, 0)
end

-- API 7_event/_4.2-OnSystemEvent.md. Only OnSDDPDeviceStatus is registered; its data is not parsed
-- (stage3b-design 1): a lost or refused link simply tries again now.
local SDDP_RETRY_MS = 10000
local last_sddp_retry
function OnSystemEvent(_data)
	if not session then
		return
	end
	local now = C4:GetTime()
	if last_sddp_retry and now - last_sddp_retry < SDDP_RETRY_MS then
		return
	end
	if session:retry_now() then
		last_sddp_retry = now
		log.info("SDDP status changed: reconnecting now")
	end
end

function OnDriverLateInit()
	C4:UpdateProperty("Driver Version", version())
	identity:init()
	ambient:late_init()
	log.info("RealAVR started, version " .. version())
	start_session()
end

function OnDriverDestroyed()
	log.info("RealAVR stopping")
	if ambient then
		ambient:stop()
	end
	if osd then
		osd:stop()
	end
	if speakers then
		speakers:stop()
	end
	stop_session()
end

function OnPropertyChanged(name)
	if name == "Debug Mode" then
		apply_debug()
	elseif name == "Command Spacing (ms)" or name == "Input Change Pause (ms)" or name == "Power On Pause (ms)" then
		-- #50, PF2: applied live, as Denon's driver: no reconnect, no re-read
		if session then
			session:set_timing({
				spacing_ms = num_property("Command Spacing (ms)", 250),
				input_pause_ms = num_property("Input Change Pause (ms)", 1250),
				power_pause_ms = num_property("Power On Pause (ms)", 4000),
			})
		end
	elseif osd_mod.PROPERTIES[name] and osd then
		osd:config_changed()
	elseif name == "Panel Follows Room Light" and ambient then
		ambient:set_enabled()
	elseif (name == "Max Volume (dB)" or name == "Enforce Max Volume") and avproxy then
		avproxy:refresh() -- the rooms' levels and a waiting volume follow the new cap (#15)
	end
end

-- API 22_miscellaneous/_23-OnBindingChanged.md: the dealer bound or unbound the ambient input (#25).
function OnBindingChanged(idBinding, _strClass, bIsBound, otherDeviceId, otherBindingId)
	if tonumber(idBinding) == ambient_mod.BINDING and ambient then
		ambient:binding(bIsBound, otherDeviceId, otherBindingId)
	end
end

-- 32_serial_network_device/_28-OnNetworkBindingChanged.md: an address was set or removed.
function OnNetworkBindingChanged(idBinding, bIsBound)
	if idBinding ~= runtime.BINDING then
		return
	end
	if bIsBound then
		start_session()
	elseif session then
		stop_session()
		C4:UpdateProperty("Connection", "Not connected")
	end
end

-- 32_serial_network_device/_27-OnConnectionStatusChanged.md
function OnConnectionStatusChanged(idBinding, nPort, strStatus)
	if session and idBinding == runtime.BINDING and nPort == runtime.PORT then
		session:status(strStatus == "ONLINE")
	end
end

-- 32_serial_network_device/_15-ReceivedFromNetwork.md
function ReceivedFromNetwork(idBinding, nPort, strData)
	if session and idBinding == runtime.BINDING and nPort == runtime.PORT then
		session:data(strData)
	end
end

-- Proxy commands: the receiver (5001: sound first, then avproxy) and the tuner (5002).
-- #35: one line per proxy command and its parameters, sorted, for hardware traces (Debug Mode only).
local function trace_proxy(idBinding, strCommand, tParams)
	if not log.is_debug() then
		return
	end
	local keys = {}
	for k in pairs(tParams) do
		keys[#keys + 1] = tostring(k)
	end
	table.sort(keys)
	local parts = {}
	for _, k in ipairs(keys) do
		parts[#parts + 1] = k .. "=" .. tostring(tParams[k])
	end
	log.debug("rx proxy " .. tostring(idBinding) .. " " .. tostring(strCommand)
		.. " {" .. table.concat(parts, ", ") .. "}")
end

function ReceivedFromProxy(idBinding, strCommand, tParams)
	tParams = tParams or {}
	idBinding = tonumber(idBinding)
	trace_proxy(idBinding, strCommand, tParams)
	if avproxy then
		if blocked(strCommand) then
			return
		end
		if idBinding == TUNER_BINDING then
			tuner:command(strCommand, tParams)
		elseif idBinding == RECEIVER_BINDING and sound:command(strCommand, tParams) ~= nil then
			return
		else
			avproxy:command(idBinding, strCommand, tParams)
		end
	else
		log.debug("proxy " .. tostring(strCommand) .. " before the session started")
	end
end

-- Composer actions arrive as LUA_ACTION with the action's command in ACTION; anything else is a
-- Programming command (stage3-design 4).
function ExecuteCommand(strCommand, tParams)
	tParams = tParams or {}
	-- #25: a wall device's ambient reading is input, not control, so it comes before the identity gate.
	if strCommand == ambient_mod.COMMAND then
		if ambient then
			ambient:command(tParams)
		end
		return
	end
	if strCommand ~= "LUA_ACTION" then
		if blocked(strCommand) then
			return
		end
		if programming and programming:execute(strCommand, tParams) == nil then
			log.debug("unknown command " .. tostring(strCommand))
		end
		return
	end
	local action = tParams.ACTION
	if action == "Reconnect" then
		start_session()
	elseif action == "Refresh State" then
		if session then
			session:refresh()
		end
		if speakers then
			speakers:refresh()
		end
	elseif action == "Confirm New Receiver" then
		identity:confirm()
		if speakers then
			speakers:forget() -- the old receiver's layout must not gate the new one (#57 review m3)
		end
		if ambient then
			ambient:on_probe_done() -- the gate opened: the panel may follow now (#26 review)
		end
	elseif action == "Receiver Standby" then
		if session and not blocked(action) then
			session:send("PWSTANDBY", { kind = "power", key = "PW" })
		end
	end
end

-- Programming conditionals (FUND 10_conditionals/_4-USINGTHETESTCONDITIONFUNCTION).
function TestCondition(strConditionName, tParams)
	if programming then
		local r = programming:test(strConditionName, tParams or {})
		if r ~= nil then
			return r
		end
	end
	return false
end
