-- RealAVR for Denon AVR-X2600H: driver entry points.
-- Copyright 2026 Cory Fair. Apache-2.0 (see LICENSE).
--
-- Skeleton (issue #1): loads, shows its version, keeps a debug switch.
-- The receiver session, proxies and Programming surface follow the v1
-- contract (docs/design.md).

local log = require("dn.log")

local function version()
	return C4:GetDriverConfigInfo("version") or ""
end

function OnDriverInit()
	log.set_debug(Properties["Debug Mode"] == "On")
end

function OnDriverLateInit()
	C4:UpdateProperty("Driver Version", version())
	log.info("RealAVR started, version " .. version())
end

function OnDriverDestroyed()
	log.info("RealAVR stopping")
end

function OnPropertyChanged(name)
	if name == "Debug Mode" then
		log.set_debug(Properties["Debug Mode"] == "On")
	end
end
