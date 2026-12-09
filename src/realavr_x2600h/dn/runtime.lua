-- RealAVR: production dependencies (the one module that touches C4 for time and the network).
-- Copyright 2026 Cory Fair. Apache-2.0.
--
-- Contract: docs/session-design.md section 1. API sources (DriverWorks API reference):
-- 34_timer/_1-SetTimer.md, 34_timer/_2-GetTime.md, 32_serial_network_device/_20-SendToNetwork.md,
-- _23-NetConnect.md, _24-NetDisconnect.md.

local log = require("dn.log")

local M = {}

M.BINDING = 6001 -- D21
M.PORT = 23 -- D2

function M.deps()
	return {
		now = function()
			return C4:GetTime()
		end,
		after = function(ms, fn)
			local t = C4:SetTimer(ms, function()
				fn()
			end)
			return {
				cancel = function()
					if t then
						t:Cancel()
						t = nil
					end
				end,
			}
		end,
		log = log,
	}
end

function M.net()
	return {
		connect = function()
			C4:NetConnect(M.BINDING, M.PORT)
		end,
		disconnect = function()
			C4:NetDisconnect(M.BINDING, M.PORT)
		end,
		send = function(data)
			C4:SendToNetwork(M.BINDING, M.PORT, data)
		end,
	}
end

-- The Programming surface's variables and events (stage3-design 4). API sources (DriverWorks API reference):
-- 36_variable/_1-AddVariable.md (OnDriverInit only; the read-only flag), _7-SetVariable.md (not in
-- OnDriverInit), 7_event/_4-FireEventByID.md (events are declared in driver.xml; not in OnDriverInit).
function M.variables()
	return {
		add = function(name, value, kind, read_only)
			return C4:AddVariable(name, value, kind, read_only and true or false)
		end,
		set = function(name, value)
			C4:SetVariable(name, value)
		end,
		fire = function(event_id)
			C4:FireEventByID(event_id)
		end,
	}
end

-- Stage 3b (#21): the stored identity. API 26.5_persistence/_3-PersistGetValue.md and
-- _4-PersistSetValue.md (from 2.10.0; usable before OnDriverLateInit).
function M.store()
	return {
		get = function(name)
			return C4:PersistGetValue(name)
		end,
		set = function(name, value)
			C4:PersistSetValue(name, value)
		end,
	}
end

return M
