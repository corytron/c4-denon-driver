-- RealAVR: the front panel follows a room's ambient light (#25). Copyright 2026 Cory Fair. Apache-2.0.
-- Contract: docs/ambient-panel-design.md. The route (connection class AMBIENT_LEVEL, command
-- AMBIENT_LIGHT_LEVEL) is measured on OS 3.4.3, not documented (AL1, AL2). Pure: Control4 calls come in `io`.

local M = {}

M.BINDING = 6002
M.CLASS = "AMBIENT_LEVEL"
M.COMMAND = "AMBIENT_LIGHT_LEVEL"
M.SETTLE_MS = 5000 -- the first reading after a bind reads 0 (AL3)
M.REBIND_MS = 30000 -- AL4
M.TRUST_MS = 6 * 3600 * 1000 -- AL8
M.POWER_SETTLE_MS = 5000 -- AL14
M.ECHO_WINDOW_MS = 10000 -- AL14: a report of a value sent this recently is our echo (#26 review)
M.QUEUE_KEY = "ambient:DIM" -- not "DIM": a waiting Dimmer Programming command is never replaced (#26 review)
M.DAYS = 7 -- AL5
M.MIN_SPAN = 2 -- AL6: a factor of 4 in light
M.GROUP_MAX = 32 -- AL3
M.RANGE_KEY = "ambient_range"
M.SOURCE_KEY = "ambient_source"

local DAY_MS = 86400000
local MAX_ID = 2147483647
local WIRE = { Bright = "BRI", Dim = "DIM", Dark = "DAR" }
local INDEX = { Dark = 1, Dim = 2, Bright = 3 }

local A = {}
A.__index = A

local function whole(v, lo, hi)
	local n = tonumber(v)
	if not n or n ~= math.floor(n) or n < lo or n > hi then
		return nil
	end
	return n
end

-- AL5: perceived light.
function M.y(level)
	return math.log(1 + level) / math.log(2)
end

-- AL7: Dark, Dim or Bright for y in [lo, hi], with hysteresis from `prev` (nil: plain thirds).
function M.verdict(y, lo, hi, prev)
	local span = hi - lo
	local h = prev and span / 12 or 0
	local p = INDEX[prev] or 2
	local b1 = lo + span / 3 + (p <= 1 and h or -h)
	local b2 = lo + 2 * span / 3 + (p <= 2 and h or -h)
	if y < b1 then
		return "Dark"
	elseif y < b2 then
		return "Dim"
	end
	return "Bright"
end

-- deps: {now, after, log}; io: see the contract section 4.
function M.new(deps, io)
	local self = setmetatable({
		deps = deps,
		log = deps.log,
		io = io,
		device = nil, -- the bound wall device
		settle_until = nil,
		level = nil, -- last reading that counted
		at = nil,
		base = nil, -- the reading's verdict (Dark/Dim/Bright), nil while unknown or learning
		learning = false,
		paused = false,
		sent = {}, -- DIM value -> when this module last sent it
		seen_dim = nil, -- the last DIM value seen (nil: never read)
		power_at = nil,
		days = {}, -- { {day, lo, hi} }
	}, A)
	self:_load_range()
	return self
end

-- range persistence: "day:lo:hi;..." (a string, so no table rules of PersistSetValue apply)
function A:_load_range()
	local s = self.io.store.get(M.RANGE_KEY)
	self.days = {}
	if type(s) ~= "string" then
		return
	end
	for d, lo, hi in s:gmatch("(%-?%d+):([%d%.eE%-]+):([%d%.eE%-]+)") do
		local day, l, h = tonumber(d), tonumber(lo), tonumber(hi)
		if day and l and h then
			self.days[#self.days + 1] = { day = day, lo = l, hi = h }
		end
	end
end

function A:_save_range()
	local parts = {}
	for _, e in ipairs(self.days) do
		parts[#parts + 1] = string.format("%d:%.4f:%.4f", e.day, e.lo, e.hi)
	end
	self.io.store.set(M.RANGE_KEY, table.concat(parts, ";"))
end

function A:_record(y)
	local today = math.floor(self.deps.now() / DAY_MS)
	local kept, found = {}, false
	for _, e in ipairs(self.days) do
		if e.day > today - M.DAYS and e.day <= today then
			if e.day == today then
				found = true
				e.lo, e.hi = math.min(e.lo, y), math.max(e.hi, y)
			end
			kept[#kept + 1] = e
		end
	end
	if not found then
		kept[#kept + 1] = { day = today, lo = y, hi = y }
	end
	self.days = kept
	self:_save_range()
end

function A:range()
	local lo, hi
	for _, e in ipairs(self.days) do
		lo = lo and math.min(lo, e.lo) or e.lo
		hi = hi and math.max(hi, e.hi) or e.hi
	end
	return lo, hi
end

-- The verdict that acts: the reading's, with a Dim or Dark one aged out to Bright after TRUST_MS (AL8).
function A:effective()
	if not self.base then
		return nil
	end
	if self.base ~= "Bright" and self.deps.now() - self.at >= M.TRUST_MS then
		return "Bright"
	end
	return self.base
end

function A:status()
	local s
	if not self.device then
		s = "Not bound"
	elseif not self.level then
		s = "Waiting for a reading"
	elseif self.learning then
		s = self.level .. " (learning)"
	else
		s = self.level .. ": " .. tostring(self:effective())
	end
	if self.paused then
		s = s .. ", paused (manual change)"
	end
	if self.rebind_unknown then
		s = s .. "; connect the sensor again once in Connections"
	end
	return s
end

function A:_show()
	self.io.show(self:status())
end

function A:_cancel(name)
	if self[name] then
		self[name].cancel()
		self[name] = nil
	end
end

function A:_forget_reading()
	self.level, self.at, self.base, self.learning = nil, nil, nil, false
	self:_cancel("age_timer")
end

function A:_evaluate()
	self:_cancel("age_timer")
	if not self.level then
		self.base = nil
		return
	end
	local lo, hi = self:range()
	if not lo or hi - lo < M.MIN_SPAN then
		self.learning, self.base = true, nil
		return
	end
	self.learning = false
	self.base = M.verdict(M.y(self.level), lo, hi, self.base)
	if self.base ~= "Bright" then
		local left = self.at + M.TRUST_MS - self.deps.now()
		if left > 0 then
			self.age_timer = self.deps.after(left, function()
				self.age_timer = nil
				self.log.info("ambient: the dark reading is 6 h old; the panel goes Bright")
				self:_show()
				self:_apply()
			end)
		end
	end
end

-- Note what the receiver's panel shows now (the silent connect read reports no change).
function A:_note_dim()
	local session = self.io.session()
	if session then
		local shows = session:state():get("settings.DIM")
		if shows ~= nil then
			self.seen_dim = shows
		end
	end
end

-- AL12: send the verdict when everything allows it.
function A:_apply()
	self:_note_dim()
	if not self.io.enabled() or self.paused or self.io.blocked() then
		return false
	end
	local v = self:effective()
	if not v then
		return false
	end
	local session = self.io.session()
	if not session or session:link_state() ~= "connected" then
		return false
	end
	local st = session:state()
	if st:get("unit.power") ~= "on" then
		return false
	end
	local wire = WIRE[v]
	if st:get("settings.DIM") == wire then
		return false
	end
	self.sent[wire] = self.deps.now()
	self.log.info("ambient: panel " .. v .. " (room reads " .. tostring(self.level) .. ")")
	session:set(
		"DIM " .. wire,
		{ kind = "set", key = M.QUEUE_KEY, name = "Panel Follows Room Light" },
		"settings.DIM",
		wire
	)
	return true
end

-- OnBindingChanged for M.BINDING.
function A:binding(bound, device, output)
	self:_forget_reading()
	if bound then
		local id = whole(device, 1, MAX_ID)
		if not id then
			self.log.info("ambient: a bind with no device id; ignored")
			self.device = nil
			self:_show()
			return
		end
		self.device = id
		self.settle_until = self.deps.now() + M.SETTLE_MS
		local out = whole(output, 1, MAX_ID)
		if out then
			self.io.store.set(M.SOURCE_KEY, id .. ":" .. out)
			self.rebind_unknown = false
		end
		self.log.info("ambient: device " .. id .. " bound; waiting for its first reading")
	else
		self.device, self.settle_until = nil, nil
		self.log.info("ambient: unbound")
	end
	self:_show()
end

local function ignore(self, why)
	self.log.debug("ambient: reading ignored: " .. why)
	return false
end

-- ExecuteCommand AMBIENT_LIGHT_LEVEL. True when the reading counted (AL3).
function A:command(params)
	if type(params) ~= "table" then
		return ignore(self, "no parameters")
	end
	local group = params.GROUP
	if group ~= nil and #tostring(group) > M.GROUP_MAX then
		return ignore(self, "a GROUP that is no device id")
	end
	if not self.device then
		return ignore(self, "nothing is bound")
	end
	if group == nil or group == "" then
		return ignore(self, "no GROUP")
	end
	if whole(group, 1, MAX_ID) ~= self.device then
		return ignore(self, "from another device")
	end
	local level = whole(params.LEVEL, 0, 255)
	if not level then
		return ignore(self, "a LEVEL that is not a whole number from 0 to 255")
	end
	local now = self.deps.now()
	if self.settle_until and now < self.settle_until then
		self.settle_until = nil
		return ignore(self, "the first message after a bind")
	end
	self.settle_until = nil
	self.level, self.at = level, now
	self:_record(M.y(level))
	self:_evaluate()
	self:_show()
	self:_apply()
	return true
end

-- AL4: re-bind the dealer's device 30 s after late init.
function A:late_init()
	local provider = whole(self.io.bound_provider(), 1, MAX_ID)
	if not provider then
		self:_show()
		return
	end
	if self.device ~= provider then
		self:_forget_reading()
		self.device = provider
	end
	self:_show()
	self:_cancel("rebind_timer")
	self.rebind_timer = self.deps.after(M.REBIND_MS, function()
		self.rebind_timer = nil
		self:rebind()
	end)
end

function A:rebind()
	local provider = whole(self.io.bound_provider(), 1, MAX_ID)
	if not provider then
		self.log.debug("ambient: nothing bound any more; no re-bind")
		return false
	end
	-- Only an output OnBindingChanged reported for this device: the Source output's id differs by model
	-- (400 measured on a C4-KD120; 202 in the c4i of combo_dimmer and switch_gen3), so none is guessed.
	local output
	local stored = self.io.store.get(M.SOURCE_KEY)
	if type(stored) == "string" then
		local d, o = stored:match("^(%d+):(%d+)$")
		if tonumber(d) == provider then
			output = tonumber(o)
		end
	end
	if not output then
		self.rebind_unknown = true
		self.log.info("ambient: device " .. provider .. " is bound but its output was never reported to this "
			.. "driver; no re-bind. Connect it again once in Connections so later starts can re-bind it")
		self:_show()
		return false
	end
	self.io.unbind()
	self.io.bind(provider, output)
	self.device = provider
	self.settle_until = self.deps.now() + M.SETTLE_MS
	if whole(self.io.bound_provider(), 1, MAX_ID) then
		self.log.info("ambient: the connection to device " .. provider .. " was made again (output " .. output .. ")")
	else
		self.log.info("ambient: the connection to device " .. provider .. " is gone after the re-bind; "
			.. "connect its Ambient Light Level (Source) again in Connections")
	end
	self:_show()
	return true
end

-- From the session's on_change.
function A:on_change(path, value)
	if path == "unit.power" then
		if value == "on" then
			self.power_at = self.deps.now()
			if self.paused then
				self.paused = false
				self.log.info("ambient: the receiver powered on; following again")
				self:_show()
			end
			self:_apply()
		end
	elseif path == "settings.DIM" then
		local before = self.seen_dim
		self.seen_dim = value
		local now = self.deps.now()
		local at = self.sent[value]
		if at and now - at < M.ECHO_WINDOW_MS then
			return -- our echo, however late or out of order
		end
		if before == nil then
			return -- the first value read is no change (#26 review)
		end
		if self.power_at and now - self.power_at < M.POWER_SETTLE_MS then
			return
		end
		self.sent = {}
		if not self.paused and self.io.enabled() then
			self.paused = true
			self.log.info("ambient: the panel was changed by hand; paused until the receiver next powers on")
			self:_show()
		end
	end
end

function A:on_probe_done()
	self:_apply()
end

-- The property turned On or Off (AL10, AL14).
function A:set_enabled()
	self.paused = false
	self:_show()
	self:_apply()
end

function A:stop()
	self:_cancel("age_timer")
	self:_cancel("rebind_timer")
end

return M
