-- RealAVR: command queue (spacing, power and input pauses, coalescing). Copyright 2026 Cory Fair. Apache-2.0.
-- One queue for every command sent to the receiver (design D5, session-design 5.1).
-- All time comes from deps.now() and deps.after(); nothing here waits for real.

local M = {}

local Queue = {}
Queue.__index = Queue

local MIN_SPACING_MS = 50

-- Entries wait in `entries`; at most one timer is pending (`timer`) and it
-- covers either the spacing/pause wait or a retry while can_send() is false.
-- `ready_at` is the earliest time the next command may go out.

local function ends_in_on(cmd)
	return cmd:sub(-2) == "ON"
end

function M.new(deps, opts)
	opts = opts or {}
	local spacing = opts.spacing_ms or 100
	if spacing < MIN_SPACING_MS then
		spacing = MIN_SPACING_MS
	end
	local self = setmetatable({
		deps = deps,
		send_fn = opts.send,
		can_send = opts.can_send,
		spacing = spacing,
		power_pause = opts.power_pause_ms or 4000, -- #47: as long as Denon's driver waits after a zone power-on
		input_pause = opts.input_pause_ms or 1250, -- #47: Denon's driver's input delay
		entries = {},
		timer = nil,
		ready_at = nil,
	}, Queue)
	return self
end

function Queue:_cancel_timer()
	if self.timer then
		self.timer:cancel()
		self.timer = nil
	end
end

function Queue:_pump()
	if self.timer or #self.entries == 0 then
		return
	end
	if self.can_send and not self.can_send() then
		-- Link is down: hold everything and look again later.
		self.timer = self.deps.after(self.spacing, function()
			self.timer = nil
			self:_pump()
		end)
		return
	end
	local now = self.deps.now()
	if self.ready_at and self.ready_at > now then
		self.timer = self.deps.after(self.ready_at - now, function()
			self.timer = nil
			self:_pump()
		end)
		return
	end
	local entry = table.remove(self.entries, 1)
	local gap = self.spacing
	local kind = entry.meta.kind
	if kind == "power" and ends_in_on(entry.cmd) then
		gap = math.max(gap, self.power_pause)
	elseif kind == "input" then
		gap = math.max(gap, self.input_pause)
	end
	self.ready_at = now + gap
	self.send_fn(entry.cmd .. "\r")
	self:_pump()
end

-- Queue a command. A waiting entry with the same meta.key is replaced in place.
-- meta.low marks a background read: it waits behind every other command.
function Queue:push(cmd, meta)
	meta = meta or {}
	local key = meta.key
	if key ~= nil then
		for _, entry in ipairs(self.entries) do
			if entry.meta.key == key then
				entry.cmd = cmd
				entry.meta = meta
				return
			end
		end
	end
	local entry = { cmd = cmd, meta = meta }
	if meta.low then
		self.entries[#self.entries + 1] = entry
	else
		-- A command from Control4 goes ahead of waiting background reads (meta.low).
		local at = #self.entries + 1
		for i, e in ipairs(self.entries) do
			if e.meta.low then
				at = i
				break
			end
		end
		table.insert(self.entries, at, entry)
	end
	self:_pump()
end

-- Drop the waiting entry with this meta.key, if any (#15 review: a re-on cancels a waiting standby).
function Queue:drop(key)
	for i, entry in ipairs(self.entries) do
		if entry.meta.key == key then
			table.remove(self.entries, i)
			return true
		end
	end
	return false
end

-- Drop every waiting entry (link loss). The spacing already owed stays.
function Queue:clear()
	self.entries = {}
	self:_cancel_timer()
end

-- Hold the next send for at least ms from now.
function Queue:pause(ms)
	local until_ms = self.deps.now() + ms
	if not self.ready_at or until_ms > self.ready_at then
		self.ready_at = until_ms
	end
end

-- Look at the queue again now (call when can_send() turns true).
function Queue:kick()
	self:_cancel_timer()
	self:_pump()
end

function Queue:size()
	return #self.entries
end

function Queue:stop()
	self:clear()
end

return M
