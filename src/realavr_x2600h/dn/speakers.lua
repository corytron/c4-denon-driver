-- RealAVR: the receiver's speaker layout, read from its Web Setup, and the surround modes it gates
-- (SM5 and SM6 of docs/surround-design.md, #57). Copyright 2026 Cory Fair. Apache-2.0.
--
-- speakers.new(deps, ctx):
--   deps  {now, after, log}
--   ctx   {web = a dn.websetup, session() -> session | nil, blocked() -> bool, show(text)}
-- Methods: :on_probe_done(), :on_change(path, value), :on_connection(state), :refresh(), :layout(), :stop().
-- Pure: M.parse(body), M.describe(layout), M.gate(layout, mode).
--
-- WHAT IS READ (the receiver's Web Setup; interface in docs/research/websetup-inventory-2026-12-09.md):
-- menu "speakers", type 3, the Speaker Config page. Read on the house receiver (2026-12-13, read-only GET):
--   <SpeakerConfig><Speaker index="N"><Value>v</Value><List>..</List>...</Speaker>...</SpeakerConfig>
-- One <Speaker> per speaker group the receiver offers; a group it does not offer is absent.
--   M.INDEX: index 0 front, 1 center, 2 subwoofer, 3 surround and 7 front height were seen (front height
--            is what that receiver's amp is assigned to). 4 surround back is ASSUMED (absent on that
--            receiver, which has none); any other index from 8 up is taken as a further height group.
--   M.CODES: 1 None, 2 Small, 3 Large (the speakers' lists); 4 and 5 are the subwoofer's two values,
--            ASSUMED Yes and No. A value outside the table is "unknown".
-- A page that does not parse leaves the layout unknown, and nothing is gated (SM5).

local M = {}

M.MENU = "speakers"
M.TYPES = { 3 }
M.PARENT = "SpeakerConfig"
M.INDEX = { [0] = "front", [1] = "center", [2] = "sub", [3] = "surround", [4] = "surround_back", [7] = "height" }
M.KEYS = { "front", "center", "surround", "surround_back", "height", "sub" }
M.CODES = { [1] = "none", [2] = "small", [3] = "large", [4] = "yes", [5] = "no" }

-- SM6: when the layout is read
M.SETTLE_MS = 1000 -- after the connect read
M.POWER_ON_MS = 15000 -- after the main zone powers on: out of the power-on path and the input selection
M.PERIOD_MS = 6 * 60 * 60 * 1000 -- while connected

local function present(v)
	return v == "small" or v == "large" or v == "yes"
end

local function absent(v)
	return v == "none" or v == "no"
end

-- The layout in an answer: { front, center, surround, surround_back, height, sub }, each "none", "small",
-- "large", "yes", "no" or "unknown" (a value the table does not know). A group the page leaves out is "none"
-- (the house receiver has no surround back entry). The answer must hold the front group, or it is not this page.
-- Returns layout, or nil and why.
function M.parse(body)
	if type(body) ~= "string" then
		return nil, "no answer"
	end
	local inner = body:match("<" .. M.PARENT .. "[^>]*>(.-)</" .. M.PARENT .. ">")
	if not inner then
		return nil, "the Speaker Config was not in the answer"
	end
	local seen = {}
	for idx, entry in inner:gmatch('<Speaker index="(%d+)"[^>]*>(.-)</Speaker>') do
		local code = tonumber(entry:match("<Value>%s*(%d+)%s*</Value>"))
		local i = tonumber(idx)
		local key = M.INDEX[i] or (i >= 8 and "height") or nil
		if key and code then
			local v = M.CODES[code] or "unknown"
			-- a further height group counts when the first one is absent
			if not (key == "height" and seen.height and seen.height ~= "none") then
				seen[key] = v
			end
		end
	end
	if seen.front == nil then
		return nil, "the Speaker Config has no front speakers"
	end
	local layout = {}
	for _, key in ipairs(M.KEYS) do
		-- surround back's index is assumed (M.INDEX), so its absence is not proof of none (#57 review m2)
		local missing = (key == "sub") and "no" or ((key == "surround_back") and "unknown" or "none")
		layout[key] = seen[key] or missing
	end
	return layout
end

-- "5.1.2: front, center, surround, front height, subwoofer": the speakers as bed.subwoofer.height, then what
-- is there.
function M.describe(layout)
	local parts = {}
	local function add(v, name, count)
		if present(v) then
			parts[#parts + 1] = name
			return count
		end
		return 0
	end
	local bed = add(layout.front, "front", 2) + add(layout.center, "center", 1) + add(layout.surround, "surround", 2)
		+ add(layout.surround_back, "surround back", 2)
	local height = add(layout.height, "front height", 2)
	local sub = add(layout.sub, "subwoofer", 1)
	if #parts == 0 then
		return "no speakers"
	end
	local count = bed .. "." .. sub .. (height > 0 and ("." .. height) or "")
	return count .. ": " .. table.concat(parts, ", ")
end

-- SM5: why the receiver will refuse `mode` with this layout, or nil. `mode.needs` says which rule applies.
-- Unknown layout (nil), or a setting the layout does not know: nothing is gated; the receiver decides.
-- The rules, from the manual ("Types of input signals, and corresponding sound modes", pp. 258-260, and "Sound
-- modes and channel output", p. 253; research doc sections 1.1 and 1.2):
--   no_height       Virtual:X and every +Virtual:X combination are barred while any height speaker is used.
--   surround_back   DTS-ES Discrete and Matrix 6.1 and Multi Ch In 7.1 need surround back speakers.
--   more_than_front Dolby Surround is barred with a front-only layout (no center, surround, surround back
--                   or height speaker).
-- Not gated, because the layout read does not tell enough: Dolby Atmos and DTS:X (the layouts that count
-- include top and Dolby Enabled speakers), and everything about headphones.
function M.gate(layout, mode)
	if not layout or not mode or not mode.needs then
		return nil
	end
	if mode.needs == "no_height" then
		if present(layout.height) then
			return "no height speakers"
		end
	elseif mode.needs == "surround_back" then
		if absent(layout.surround_back) then
			return "surround back speakers"
		end
	elseif mode.needs == "more_than_front" then
		if absent(layout.center) and absent(layout.surround) and absent(layout.surround_back)
			and absent(layout.height) then
			return "more than front speakers"
		end
	end
	return nil
end

local Speakers = {}
Speakers.__index = Speakers

function M.new(deps, ctx)
	return setmetatable({ deps = deps, ctx = ctx }, Speakers)
end

-- The layout last read, or nil (unknown: not read yet, or never readable).
function Speakers:layout()
	return self.current
end

function Speakers:_connected()
	local s = self.ctx.session()
	return s ~= nil and s:link_state() == "connected"
end

function Speakers:_cancel(name)
	if self[name] then
		self[name].cancel()
		self[name] = nil
	end
end

-- One read at `ms` from now. A later request replaces an earlier one that is still waiting.
function Speakers:_schedule(ms)
	if self.stopped then
		return
	end
	self:_cancel("timer")
	self.timer = self.deps.after(ms, function()
		self.timer = nil
		self:_read()
	end)
end

-- SM6, every 6 hours while connected: restarts after each read, whatever started it.
function Speakers:_periodic()
	self:_cancel("periodic")
	if self.stopped then
		return
	end
	self.periodic = self.deps.after(M.PERIOD_MS, function()
		self.periodic = nil
		self:_read()
	end)
end

function Speakers:on_probe_done()
	self:_schedule(M.SETTLE_MS)
	self:_periodic()
end

function Speakers:on_change(path, value)
	if path == "main.power" and value == "on" then
		self:_schedule(M.POWER_ON_MS)
	end
end

function Speakers:on_connection(state)
	if state ~= "connected" then
		self:_cancel("timer")
		self:_cancel("periodic")
	end
end

-- Composer's Refresh State action.
-- A different receiver was confirmed: its layout is not the old one's (#57 review m3).
function Speakers:forget()
	self.current = nil
	self.found_type = nil
	self.ctx.show("Not read yet")
	self:refresh()
end

function Speakers:refresh()
	if self.stopped then
		return
	end
	self:_cancel("timer")
	self:_read()
end

function Speakers:_fail(why)
	self.deps.log.info("speakers: layout not read: " .. tostring(why))
	if not self.current then
		self.ctx.show("Not read: " .. tostring(why))
	end
end

function Speakers:_succeed(layout)
	local text = M.describe(layout)
	if not self.current or M.describe(self.current) ~= text then
		self.deps.log.info("speakers: layout " .. text)
	end
	self.current = layout
	self.ctx.show(text)
end

function Speakers:_read()
	if self.stopped or self.running then
		return
	end
	if self.ctx.blocked() then
		self.deps.log.info("speakers: not read while the identity check refuses commands")
		self:_periodic() -- keep the 6-hour chain alive (#57 review m3)
		return
	end
	if not self:_connected() then
		return
	end
	self.running = true
	self:_periodic()
	local web = self.ctx.web
	local host = web:host() -- one address for the whole read
	local order = {}
	if self.found_type then
		order[1] = self.found_type
	end
	for _, t in ipairs(M.TYPES) do
		if t ~= self.found_type then
			order[#order + 1] = t
		end
	end
	local function done(layout, why, ctype)
		self.running = false
		if layout then
			self.found_type = ctype
			self:_succeed(layout)
		else
			self:_fail(why)
		end
	end
	local function try(i)
		web:get(M.MENU, order[i], function(ok, body)
			if self.stopped then
				return
			end
			if not ok then
				return done(nil, body)
			end
			local layout, why = M.parse(body)
			if layout then
				return done(layout, nil, order[i])
			end
			if order[i + 1] then
				return try(i + 1)
			end
			done(nil, why)
		end, host)
	end
	try(1)
end

function Speakers:stop()
	self.stopped = true
	self:_cancel("timer")
	self:_cancel("periodic")
end

return M
