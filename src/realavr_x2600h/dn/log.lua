-- RealAVR: driver log. Copyright 2026 Cory Fair. Apache-2.0.
-- Info lines always go to the driver's log; debug lines only while the
-- "Debug Mode" property is On.

local M = {}

local debug_on = false

function M.set_debug(on)
	debug_on = on and true or false
end

function M.is_debug()
	return debug_on
end

function M.info(msg)
	print("[RealAVR] " .. tostring(msg))
end

function M.debug(msg)
	if debug_on then
		print("[RealAVR debug] " .. tostring(msg))
	end
end

return M
