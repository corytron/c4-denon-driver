-- RealAVR for Denon AVR-X2600H: driver entry points.
-- Copyright 2026 Cory Fair. Apache-2.0 (see LICENSE).
--
-- Stage 1 (issue #9): the receiver session (docs/session-design.md). The proxies and
-- the Programming surface follow in stage 2 (docs/design.md section 13).

local log = require("dn.log")
local runtime = require("dn.runtime")
local session_mod = require("dn.session")

local session

local function version()
	return C4:GetDriverConfigInfo("version") or ""
end

local function num_property(name, default)
	return tonumber(Properties[name]) or default
end

local function start_session()
	if session then
		session:stop()
	end
	session = session_mod.new(runtime.deps(), runtime.net(), {
		on_connection = function(label)
			C4:UpdateProperty("Connection", label)
			log.info("connection: " .. label)
		end,
		on_change = function(path, value)
			log.debug("state " .. tostring(path) .. " = " .. tostring(value))
		end,
		on_refused = function(name)
			C4:UpdateProperty("Last Refused", name .. " at " .. os.date("%Y-%m-%d %H:%M:%S"))
		end,
	}, {
		spacing_ms = num_property("Command Spacing (ms)", 100),
		input_pause_ms = num_property("Input Change Pause (ms)", 1000),
	})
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
	if session then
		session:stop()
		session = nil
	end
end

function OnPropertyChanged(name)
	if name == "Debug Mode" then
		log.set_debug(Properties["Debug Mode"] == "On")
	elseif name == "Command Spacing (ms)" or name == "Input Change Pause (ms)" then
		start_session()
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
		session:stop()
		session = nil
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
