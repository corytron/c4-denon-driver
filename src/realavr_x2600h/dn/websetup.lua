-- RealAVR: the receiver's Web Setup client (HTTPS 10443). Copyright 2026 Cory Fair. Apache-2.0.
-- Contract: docs/osd-design.md section 1 (OS1-OS4); the interface: docs/research/websetup-inventory-2026-12-09.md.
--
-- websetup.new(deps, transport):
--   deps       {now, after, log}
--   transport  {host() -> address | nil, get(url, done(code | nil, body | nil, err | nil))}
--              (dn.runtime.web(): C4:url with the receiver's self-signed certificate accepted, OS4); get is given the
--              size cap as a third argument and fails with the error "answer too large" past it (FU9)
-- Methods: :host(), :get(menu, type, cb, host?), :set(menu, type, parent, leaf, value, cb, host?), :stop().
--   cb(ok, body_or_err, code): one request at a time, in order (OS3).
-- Pure helpers: M.leaf(body, parent, leaf) -> value, writable; M.data(parent, leaf, value); M.encode(s).

local M = {}

M.PORT = 10443
M.TIMEOUT_MS = 15000 -- the transfer's own limit is 10 s; this guard only covers a transfer that never ends
M.MAX_BODY = 16384
M.LOCKED = 423
M.RETRY_MS = 2000 -- FU9: the wait before the one quiet retry of a transient failure

-- FU9: a 5xx answer or a timeout (our guard's, or the transfer's own) may pass by itself; anything else (423, 404, a
-- refused connection, an oversized answer) will not.
function M.transient(code, err)
	if err ~= nil then
		local e = tostring(err):lower()
		return e:find("timed out", 1, true) ~= nil or e:find("timeout", 1, true) ~= nil
	end
	return code ~= nil and code >= 500 and code <= 599
end

-- Only the menus this driver reads or writes; nothing from outside these tables reaches a URL (OS4).
local MENUS = { video = true, general = true, speakers = true }
local VERBS = { get = "get_config", set = "set_config" }

local function valid_name(s)
	return type(s) == "string" and s:match("^%a%w*$") ~= nil
end

function M.encode(s)
	return (tostring(s):gsub("[^%w%-%._~]", function(c)
		return string.format("%%%02X", c:byte())
	end))
end

function M.data(parent, leaf, value)
	return "<" .. parent .. "><" .. leaf .. ">" .. tostring(value) .. "</" .. leaf .. "></" .. parent .. ">"
end

-- The whole number in <leaf> inside the first <parent> element, and whether the page offers it as
-- selectable (no display attribute or display="3", and not gray="1"). nil when the parent or the leaf is missing.
function M.leaf(body, parent, leaf)
	if type(body) ~= "string" or not valid_name(parent) or not valid_name(leaf) then
		return nil
	end
	local section = body:match("<" .. parent .. "[%s>].-</" .. parent .. ">")
	if not section then
		return nil
	end
	local attrs, v = section:match("<" .. leaf .. "(%s[^>]*)>%s*(%-?%d+)%s*<")
	if not v then
		v = section:match("<" .. leaf .. ">%s*(%-?%d+)%s*<")
		attrs = ""
	end
	if not v then
		return nil
	end
	local display = attrs:match('display%s*=%s*"(%d+)"')
	local gray = attrs:match('gray%s*=%s*"(%d+)"')
	return tonumber(v), (display == nil or display == "3") and gray ~= "1"
end

local Web = {}
Web.__index = Web

function M.new(deps, transport)
	return setmetatable({ deps = deps, transport = transport, queue = {}, busy = false }, Web)
end

-- The receiver's address now; a pass fixes it for all its requests (#30 review M2).
function Web:host()
	return self.transport.host()
end

-- `host` (optional): the address to use instead of asking the transport again.
function Web:get(menu, ctype, cb, host)
	self:_push({ verb = "get", menu = menu, ctype = ctype, cb = cb, host = host })
end

function Web:set(menu, ctype, parent, leaf, value, cb, host)
	if not valid_name(parent) or not valid_name(leaf) or not tostring(value):match("^%-?%d+$") then
		cb(false, "invalid setting", nil)
		return
	end
	self:_push({ verb = "set", menu = menu, ctype = ctype, data = M.data(parent, leaf, value), cb = cb, host = host })
end

function Web:stop()
	self.stopped = true
	self.queue = {}
end

function Web:_push(req)
	if self.stopped then
		return
	end
	self.queue[#self.queue + 1] = req
	self:_next()
end

local function url_of(host, req)
	return "https://" .. host .. ":" .. M.PORT .. "/ajax/" .. req.menu .. "/" .. VERBS[req.verb] .. "?type="
		.. req.ctype .. (req.data and ("&data=" .. M.encode(req.data)) or "")
end

local function failure(code, body)
	if code == M.LOCKED then
		return "Setup Lock is on at the receiver"
	elseif code ~= 200 then
		return "HTTP " .. tostring(code)
	elseif type(body) ~= "string" then
		return "no answer"
	elseif #body > M.MAX_BODY then
		return "answer too large"
	end
	return nil
end

function Web:_next()
	if self.busy or self.stopped or #self.queue == 0 then
		return
	end
	local req = table.remove(self.queue, 1)
	if not MENUS[req.menu] or not VERBS[req.verb] or type(req.ctype) ~= "number" or req.ctype % 1 ~= 0 then
		req.cb(false, "invalid request", nil)
		return self:_next()
	end
	local host = req.host or self.transport.host()
	if type(host) ~= "string" or not host:match("^[%w%.%-]+$") then
		req.cb(false, "no receiver address", nil)
		return self:_next()
	end
	self.busy = true
	local retried = false
	local function complete(code, body, why)
		self.busy = false
		if self.stopped then
			return
		end
		if why then
			self.deps.log.debug("web setup " .. req.verb .. " " .. req.menu .. "/" .. req.ctype .. ": " .. why)
			req.cb(false, why, code)
		else
			req.cb(true, body, code)
		end
		self:_next()
	end
	local attempt
	-- FU9: an HTTP 5xx or a timeout is transient: one more try after RETRY_MS, quietly (#39.3). The request keeps its
	-- place: nothing else goes out meanwhile, and the caller hears only the second answer.
	local function finish_attempt(code, body, err)
		code = tonumber(code)
		local why = err and tostring(err) or failure(code, body)
		if why and not retried and M.transient(code, err) and not self.stopped then
			retried = true
			self.deps.log.debug("web setup " .. req.verb .. " " .. req.menu .. "/" .. req.ctype .. ": " .. why
				.. ", trying again")
			self.deps.after(M.RETRY_MS, function()
				if not self.stopped then
					attempt()
				end
			end)
			return
		end
		complete(code, body, why)
	end
	attempt = function()
		local finished = false
		local guard
		local function finish(code, body, err)
			if finished then
				return
			end
			finished = true
			if guard then
				guard.cancel()
			end
			finish_attempt(code, body, err)
		end
		guard = self.deps.after(M.TIMEOUT_MS, function()
			finish(nil, nil, "timed out")
		end)
		local ok, err = pcall(self.transport.get, url_of(host, req), finish, M.MAX_BODY)
		if not ok then
			finish(nil, nil, tostring(err))
		end
	end
	attempt()
end

return M
