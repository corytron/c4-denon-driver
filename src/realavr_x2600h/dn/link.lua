-- RealAVR: connection state machine (heartbeat, reconnect, refused). Copyright 2026 Cory Fair. Apache-2.0.
-- Implements design D6 and session-design 5.2. Time comes from deps.now()/deps.after() only.

local M = {}

local Link = {}
Link.__index = Link

local HEARTBEAT_MS = 5000 -- PF4 (#56): Denon's driver polls PW? after 5 s of silence
local MAX_UNANSWERED = 5 -- and drops the link at the sixth silent poll: about 30 s
local CONNECT_TIMEOUT_MS = 10000
local REFUSED_WINDOW_MS = 3000
local REFUSED_STREAK = 2
local READY_MS = 1000
local RECONNECT_MS = 5000 -- every 5 s while down, refused or not
local REFUSED_DETAIL = "another client may hold the receiver"

function M.new(deps, net, handlers)
	handlers = handlers or {}
	local parser = handlers.parser
	if not parser then
		parser = require("dn.parser").new(deps)
	end
	return setmetatable({
		deps = deps,
		net = net,
		handlers = handlers,
		parser = parser,
		cur = "idle",
		timers = {},
		refused_count = 0,
		unanswered = 0,
		got_line = false,
		fired = false,
		online_at = nil,
	}, Link)
end

function Link:_set_timer(name, ms, fn)
	self:_clear_timer(name)
	self.timers[name] = self.deps.after(ms, function()
		self.timers[name] = nil
		fn()
	end)
end

function Link:_clear_timer(name)
	local t = self.timers[name]
	if t then
		self.timers[name] = nil
		t:cancel()
	end
end

function Link:_clear_all_timers()
	for name in pairs(self.timers) do
		self:_clear_timer(name)
	end
end

function Link:_set_state(new, detail)
	if self.cur == new then
		return
	end
	self.cur = new
	if self.handlers.on_state then
		self.handlers.on_state(new, detail)
	end
end

function Link:state()
	return self.cur
end

function Link:_begin_connect()
	self:_clear_all_timers()
	self.unanswered = 0
	self.got_line = false
	self.fired = false
	self:_set_state("connecting")
	self:_set_timer("connect", CONNECT_TIMEOUT_MS, function()
		self.deps.log.debug("link: connect timeout")
		self.net.disconnect()
		self:_fail("lost", "connect timeout")
	end)
	self.net.connect()
end

-- Enter lost/refused and schedule the reconnect, the same 5 s whatever the cause.
function Link:_fail(new_state, detail)
	self:_clear_all_timers()
	self:_set_state(new_state, detail)
	self:_set_timer("reconnect", RECONNECT_MS, function()
		if self.cur == "lost" or self.cur == "refused" then
			self:_begin_connect()
		end
	end)
end

function Link:_arm_silence()
	self:_set_timer("silence", HEARTBEAT_MS, function()
		if self.cur ~= "connected" then
			return
		end
		if self.unanswered >= MAX_UNANSWERED then
			self.deps.log.info("link: receiver silent, reconnecting")
			self.net.disconnect()
			self:_fail("lost", "no answer to heartbeat")
			return
		end
		-- Through the queue when the session gives one (D5 spacing and pauses, #11). Then a heartbeat counts
		-- as unanswered once it is written, not when it is pushed, so a long Power On Pause cannot drop the
		-- link (FU2, #61 m4); written() is called by the queue at that moment.
		if self.handlers.heartbeat then
			self.handlers.heartbeat("PW?", function()
				if self.cur == "connected" then
					self.unanswered = self.unanswered + 1
				end
			end)
		else
			self.unanswered = self.unanswered + 1
			self.net.send("PW?\r")
		end
		self:_arm_silence()
	end)
end

function Link:_fire_connected()
	if self.fired or self.cur ~= "connected" then
		return
	end
	self.fired = true
	self:_clear_timer("ready")
	if self.handlers.on_connected then
		self.handlers.on_connected()
	end
end

function Link:_online()
	self:_clear_timer("connect")
	self:_clear_timer("reconnect")
	self.online_at = self.deps.now()
	self.unanswered = 0
	self.got_line = false
	self.fired = false
	self:_set_state("connected")
	self:_arm_silence()
	self:_set_timer("ready", READY_MS, function()
		self:_fire_connected()
	end)
end

function Link:start()
	if self.cur == "idle" or self.cur == "stopped" then
		self.refused_count = 0
		self:_begin_connect()
	end
end

-- Stage 3b (#21): a lost or refused link connects now instead of waiting out the 5 s.
-- Returns true when it started a connect.
function Link:retry_now()
	if self.cur ~= "lost" and self.cur ~= "refused" then
		return false
	end
	self:_clear_timer("reconnect")
	self:_begin_connect()
	return true
end

function Link:stop()
	if self.cur == "stopped" then
		return
	end
	local was = self.cur
	self:_clear_all_timers()
	self.cur = "idle" -- so _set_state reports the change
	if was == "connecting" or was == "connected" then
		self.net.disconnect()
	end
	self:_set_state("stopped")
end

function Link:status(online)
	local up = online == "ONLINE" or online == true
	local c = self.cur
	if c == "idle" or c == "stopped" then
		return
	end
	if up then
		if c ~= "connected" then
			self:_online()
		end
		return
	end
	if c == "connecting" then
		-- Before ONLINE, an OFFLINE is the echo of an earlier session's disconnect (a restart,
		-- #11); a connect that really fails is caught by the connect timeout.
		return
	elseif c == "connected" then
		local quick = (self.deps.now() - self.online_at) <= REFUSED_WINDOW_MS and not self.got_line
		if quick then
			self.refused_count = self.refused_count + 1
		else
			self.refused_count = 0
		end
		if self.refused_count >= REFUSED_STREAK then
			self:_fail("refused", REFUSED_DETAIL)
		else
			self:_fail("lost", "connection closed")
		end
	end
	-- OFFLINE in lost/refused: the echo of our own disconnect; nothing to do.
end

function Link:data(chunk)
	if self.cur ~= "connected" then
		return
	end
	local lines = self.parser:feed(chunk)
	for _, line in ipairs(lines) do
		if self.cur ~= "connected" then
			return
		end
		self.got_line = true
		self.refused_count = 0
		self.unanswered = 0
		self:_arm_silence()
		if self.handlers.on_line then
			self.handlers.on_line(line)
		end
		self:_fire_connected()
	end
end

-- Write one line (CR added when missing). False when not connected.
function Link:send(line)
	if self.cur ~= "connected" then
		return false
	end
	if line:sub(-1) ~= "\r" then
		line = line .. "\r"
	end
	self.net.send(line)
	return true
end

return M
