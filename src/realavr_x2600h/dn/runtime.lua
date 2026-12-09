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

return M
