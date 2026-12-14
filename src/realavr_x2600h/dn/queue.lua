-- RealAVR: command queue (spacing, power and input pauses, coalescing). Copyright 2026 Cory Fair. Apache-2.0.
-- One queue for every command sent to the receiver (design D5, session-design 5.1).
-- All time comes from deps.now() and deps.after(); nothing here waits for real.

local M = {}

local Queue = {}
Queue.__index = Queue

local MIN_SPACING_MS = 50
local MAX_SPACING_MS = 2500

-- Entries wait in `entries`; at most one timer is pending (`timer`) and it
-- covers either the spacing/pause wait or a retry while can_send() is false.
-- The earliest time the next command may go out is the later of `pause_until` (queue:pause) and the gap
-- the last send owes (`last_at` plus the gap of its kind), so a live change of timing (PF2) is felt at once.

local function ends_in_on(cmd)
	return cmd:sub(-2) == "ON"
end

local function clamp_spacing(ms)
	if ms < MIN_SPACING_MS then
		return MIN_SPACING_MS
	end
	if ms > MAX_SPACING_MS then
		return MAX_SPACING_MS
	end
	return ms
end

function M.new(deps, opts)
	opts = opts or {}
	local spacing = clamp_spacing(opts.spacing_ms or 250) -- PF1 (#50): Denon's driver's default
	local self = setmetatable({
		deps = deps,
		send_fn = opts.send,
		can_send = opts.can_send,
		spacing = spacing,
		power_pause = opts.power_pause_ms or 4000, -- #47: as long as Denon's driver waits after a zone power-on
		input_pause = opts.input_pause_ms or 1250, -- #47: Denon's driver's input delay
		entries = {},
		timer = nil,
		last_at = nil, -- when the last command went out (or the idle wait began)
		last_kind = nil, -- "power", "input" or "spacing": which gap that command owes
		last_pause = nil, -- meta.pause_ms of that command: a gap of its own (PF5, the tuner's band select)
		pause_until = nil,
		pause_from = nil, -- when that pause was asked, so a clock step back can not stretch it
	}, Queue)
	return self
end

function Queue:_cancel_timer()
	if self.timer then
		self.timer:cancel()
		self.timer = nil
	end
end

-- The gap a command of this kind owes the one after it.
function Queue:_gap(kind)
	local gap = self.spacing
	if kind == "power" then
		gap = math.max(gap, self.power_pause)
	elseif kind == "input" then
		gap = math.max(gap, self.input_pause)
	end
	if self.last_pause then
		gap = math.max(gap, self.last_pause)
	end
	return gap
end

-- A timer fired before the wall clock reached its due time: the clock stepped back while it ran. Carry the
-- anchors back by that step, so the time that really passed stays counted.
function Queue:_resync(due)
	local back = due - self.deps.now()
	if back > 0 then
		if self.last_at then
			self.last_at = self.last_at - back
		end
		if self.pause_until then
			self.pause_until = self.pause_until - back
			self.pause_from = self.pause_from - back
		end
	end
end

-- The wall clock may step backwards (NTP at boot, #11). A wait is anchored at the moment it began, and
-- the anchor follows the clock back, so no wait ever exceeds the gap its command owes (FU1).
function Queue:_ready_at()
	local now = self.deps.now()
	if self.last_at and now < self.last_at then
		self.last_at = now
	end
	if self.pause_until and self.pause_from and now < self.pause_from then
		self.pause_until = self.pause_until - (self.pause_from - now)
		self.pause_from = now
	end
	local at = self.pause_until
	if self.last_at then
		local owed = self.last_at + self:_gap(self.last_kind)
		if not at or owed > at then
			at = owed
		end
	end
	return at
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
	local ready_at = self:_ready_at()
	if ready_at and ready_at > now then
		local due = now + (ready_at - now)
		self.timer = self.deps.after(ready_at - now, function()
			self.timer = nil
			self:_resync(due)
			self:_pump()
		end)
		return
	end
	local entry = table.remove(self.entries, 1)
	local kind = entry.meta.kind
	local owes = "spacing"
	if kind == "power" and ends_in_on(entry.cmd) then
		owes = "power"
	elseif kind == "input" and not entry.meta.repeat_input then
		owes = "input" -- PF3: a repeat of the zone's input waits only the spacing
	end
	self.last_at = now
	self.last_kind = owes
	self.last_pause = entry.meta.pause_ms
	self.send_fn(entry.cmd .. "\r")
	if entry.meta.on_sent then
		entry.meta.on_sent() -- FU2: the caller counts a command only once it is written
	end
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
	-- PF1: the first command after idle waits the spacing too.
	local now = self.deps.now()
	local ready_at = self:_ready_at()
	if #self.entries == 0 and not self.timer and (not ready_at or ready_at <= now) then
		self.last_at = now
		self.last_kind = "spacing"
		self.last_pause = nil
	end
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

-- Is an entry with this meta.key waiting?
function Queue:has(key)
	for _, entry in ipairs(self.entries) do
		if entry.meta.key == key then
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
	local now = self.deps.now()
	local until_ms = now + ms
	if not self.pause_until or until_ms > self.pause_until then
		self.pause_until = until_ms
		self.pause_from = now
	end
end

-- PF2: take new timing at once (no reconnect). Any of spacing_ms, power_pause_ms, input_pause_ms; a field
-- left out stays. A wait already running is worked out again with the new values.
function Queue:set_timing(t)
	t = t or {}
	if t.spacing_ms then
		self.spacing = clamp_spacing(t.spacing_ms)
	end
	if t.power_pause_ms then
		self.power_pause = math.max(0, t.power_pause_ms)
	end
	if t.input_pause_ms then
		self.input_pause = math.max(0, t.input_pause_ms)
	end
	self:kick()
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
