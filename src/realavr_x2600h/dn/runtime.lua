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

-- #28: the receiver's Web Setup over HTTPS (docs/osd-design.md OS1, OS3, OS4). API sources: 35_url/_5-Get.md,
-- _8-OnDone.md (responses in order; errCode 0 on success, -1 when a callback aborted), _9-OnHeaders.md (true
-- aborts), _7-OnBodyChunk.md (func(transfer, response, chunk), documented since 2.10.5: true aborts the transfer, and
-- the body is then not in the response table, so it is assembled here; FU9 uses it to stop at the size cap),
-- _12-SetOption.md / _13-SetOptions.md (timeout, connect_timeout, fail_on_error, ssl_verify_peer, ssl_verify_host);
-- 32_serial_network_device/_2-GetBindingAddress.md (not in OnDriverInit).
-- The receiver's certificate is self-signed with no usable name, so it cannot be verified (OS4); nothing
-- secret is sent, and a redirect is refused.
function M.web()
	return {
		host = function()
			return C4:GetBindingAddress(M.BINDING)
		end,
		get = function(url, done, max_body)
			local redirect, oversized
			local chunks, size = {}, 0
			local transfer = C4:url()
			transfer:SetOptions({
				timeout = 10,
				connect_timeout = 5,
				fail_on_error = false,
				ssl_verify_peer = false,
				ssl_verify_host = false,
			})
			transfer:OnHeaders(function(_, response)
				local code = type(response) == "table" and tonumber(response.code) or nil
				chunks, size = {}, 0 -- a new response: an earlier one's body (a 100 or 401) is not this one's (#67)
				if code and code >= 300 and code <= 399 then
					redirect = code
					return true
				end
				return false
			end)
			transfer:OnBodyChunk(function(_, _, chunk)
				size = size + #chunk
				if max_body and size > max_body then
					oversized = true
					return true
				end
				chunks[#chunks + 1] = chunk
				return false
			end)
			transfer:OnDone(function(_, responses, err_code, err_msg)
				if redirect then
					return done(nil, nil, "redirect " .. redirect .. " refused")
				elseif oversized then
					return done(nil, nil, "answer too large")
				elseif err_code ~= 0 then
					return done(nil, nil, tostring(err_msg or ("error " .. tostring(err_code))))
				end
				local r = type(responses) == "table" and responses[#responses] or nil
				if type(r) ~= "table" then
					return done(nil, nil, "no response")
				end
				done(r.code, table.concat(chunks))
			end)
			transfer:Get(url, {})
		end,
	}
end

return M
