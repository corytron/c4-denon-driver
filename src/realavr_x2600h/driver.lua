-- RealAVR for Denon AVR-X2600H: driver entry points.
-- Copyright 2026 Cory Fair. Apache-2.0 (see LICENSE).
--
-- Stage 1 (#9): the receiver session (docs/session-design.md). Stage 2 (#15): the
-- receiver proxy, power, volume and inputs (docs/stage2-design.md). The tuner, surround
-- and the Programming surface follow in stage 3 (docs/design.md section 13).

local log = require("dn.log")
local runtime = require("dn.runtime")
local session_mod = require("dn.session")
local avproxy_mod = require("dn.avproxy")

local session, avproxy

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
		step_main = tonumber(Properties["Volume Step Main (dB)"]) or 1,
		step_z2 = tonumber(Properties["Volume Step Zone 2 (dB)"]) or 1,
		standby_all_off = on_off("Standby When All Zones Are Off", false),
	}
end

local function stop_session()
	if avproxy then
		avproxy:stop()
		avproxy = nil
	end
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

local function start_session()
	stop_session()
	local deps = runtime.deps()
	local hooks = {}
	session = session_mod.new(deps, runtime.net(), hooks, {
		spacing_ms = num_property("Command Spacing (ms)", 100),
		input_pause_ms = num_property("Input Change Pause (ms)", 1000),
	})
	avproxy = avproxy_mod.new(deps, session, function(binding, command, params)
		C4:SendToProxy(binding, command, params)
	end, proxy_props)
	local proxy = avproxy
	hooks.on_connection = function(label, state)
		C4:UpdateProperty("Connection", label)
		log.info("connection: " .. label)
		proxy:on_connection(state)
	end
	hooks.on_change = function(path, value)
		log.debug("state " .. tostring(path) .. " = " .. tostring(value))
		proxy:on_change(path, value)
	end
	hooks.on_refused = function(name)
		C4:UpdateProperty("Last Refused", name .. " at " .. os.date("%Y-%m-%d %H:%M:%S"))
	end
	hooks.on_probe_done = function()
		proxy:on_probe_done()
	end
	session:start()
end

function OnDriverInit()
	log.set_debug(Properties["Debug Mode"] == "On")
end

function OnDriverLateInit()
	C4:UpdateProperty("Driver Version", version())
	log.info("RealAVR started, version " .. version())
	start_session()
end

function OnDriverDestroyed()
	log.info("RealAVR stopping")
	stop_session()
end

function OnPropertyChanged(name)
	if name == "Debug Mode" then
		log.set_debug(Properties["Debug Mode"] == "On")
	elseif name == "Command Spacing (ms)" or name == "Input Change Pause (ms)" then
		start_session()
	elseif (name == "Max Volume (dB)" or name == "Enforce Max Volume") and avproxy then
		avproxy:refresh() -- the rooms' levels and a waiting volume follow the new cap (#15)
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

-- Proxy commands (receiver 5001; tuner and media players are logged in stage 2).
function ReceivedFromProxy(idBinding, strCommand, tParams)
	if avproxy then
		avproxy:command(idBinding, strCommand, tParams or {})
	else
		log.debug("proxy " .. tostring(strCommand) .. " before the session started")
	end
end

-- Composer actions arrive as LUA_ACTION with the action's command in ACTION.
function ExecuteCommand(strCommand, tParams)
	tParams = tParams or {}
	if strCommand ~= "LUA_ACTION" then
		return
	end
	local action = tParams.ACTION
	if action == "Reconnect" then
		start_session()
	elseif action == "Receiver Standby" then
		if session then
			session:send("PWSTANDBY", { kind = "power", key = "PW" })
		end
	end
end
