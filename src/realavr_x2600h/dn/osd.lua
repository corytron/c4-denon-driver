-- RealAVR: the receiver's on-screen displays (#28). Copyright 2026 Cory Fair. Apache-2.0.
-- Contract: docs/osd-design.md section 2 (OS5-OS10).
--
-- osd.new(deps, ctx):
--   deps  {now, after, log}
--   ctx   {web = a dn.websetup, config() -> M.config(...) table, session() -> session | nil,
--          blocked() -> bool, show(status), publish(key, label)}
-- Methods: :on_probe_done(), :on_change(path, value), :config_changed(), :command(cmd, params) (the
--   Programming route "osd": INFO {STATE}, VOLUME {MODE}), :stop().
-- Pure: M.config(props), M.wanted(cfg, input_code, overrides), M.PROPERTIES.

local inputs = require("dn.inputs")
local websetup = require("dn.websetup")

local M = {}

M.SETTLE_MS = 1000
M.RETRY_MS = 30000
-- The receiver answers a read with the old value for a few seconds after a write (measured 2026-12-09: a read
-- about 4 s after the write still showed it, while the screen already followed; Info took 7-10 s): the read-back
-- waits.
M.VERIFY_MS = 15000
M.LEAVE = "Leave as set"
M.OWN = "Source's own"
M.FOLLOW = "Follow Property"

-- OS2: what each setting is at the receiver, and its codes by property label.
M.ITEMS = {
	volume = { menu = "video", ctype = 7, parent = "OnScreenDisplay", leaf = "Volume", name = "Volume",
		codes = { Bottom = 1, Top = 2, Off = 3 } },
	info = { menu = "video", ctype = 7, parent = "OnScreenDisplay", leaf = "Info", name = "Info",
		codes = { Off = 0, On = 1 } },
	now_playing = { menu = "video", ctype = 7, parent = "OnScreenDisplay", leaf = "NowPlaying", name = "Now Playing",
		codes = { ["Always On"] = 1, ["Auto Off"] = 2 } },
	eco_meter = { menu = "general", ctype = 3, parent = "ECO", leaf = "OnScreenDisplay", name = "ECO meter",
		codes = { ["Always On"] = 1, Auto = 2, Off = 3 } },
	alerts = { menu = "general", ctype = 12, parent = "Notifications", leaf = "Alerts", name = "Alerts",
		codes = { Off = 0, On = 1 } },
}
M.ORDER = { "volume", "info", "now_playing", "eco_meter", "alerts" }
M.MENUS = { { "video", 7 }, { "general", 3 }, { "general", 12 } }

for _, item in pairs(M.ITEMS) do
	item.labels = {}
	for label, code in pairs(item.codes) do
		item.labels[code] = label
	end
end

-- OS5: the properties, by name; the per-input ones follow dn.inputs.
M.SETTING_PROPERTIES = {
	["Volume OSD"] = "volume",
	["Info OSD"] = "info",
	["Now Playing OSD"] = "now_playing",
	["ECO Meter OSD"] = "eco_meter",
	["Notification Alerts"] = "alerts",
}
M.PROPERTIES = {}
for name in pairs(M.SETTING_PROPERTIES) do
	M.PROPERTIES[name] = true
end
function M.input_property(source)
	return "Volume OSD on " .. source.name
end
for _, s in ipairs(inputs.SOURCES) do
	M.PROPERTIES[M.input_property(s)] = true
end

-- The rules' input, from the Properties table: nil for "Leave as set" (or a value the item has no code for).
function M.config(props)
	local cfg = { own = {} }
	for name, key in pairs(M.SETTING_PROPERTIES) do
		local v = props[name]
		if v ~= nil and v ~= M.LEAVE and M.ITEMS[key].codes[v] ~= nil then
			cfg[key] = v
		end
	end
	if cfg.volume == "Off" then
		cfg.volume = nil -- the property offers Top and Bottom only
	end
	for _, s in ipairs(inputs.SOURCES) do
		if props[M.input_property(s)] == M.OWN then
			cfg.own[s.code] = true
		end
	end
	return cfg
end

-- OS6: the wanted label of each setting (nil: leave it alone).
function M.wanted(cfg, input_code, overrides)
	overrides = overrides or {}
	local w = {}
	if overrides.volume then
		w.volume = overrides.volume
	elseif cfg.volume and input_code ~= nil and inputs.by_code(input_code) then
		w.volume = cfg.own[input_code] and "Off" or cfg.volume
	end
	w.info = overrides.info or cfg.info
	w.now_playing = cfg.now_playing
	w.eco_meter = cfg.eco_meter
	w.alerts = cfg.alerts
	return w
end

local Osd = {}
Osd.__index = Osd

function M.new(deps, ctx)
	return setmetatable({ deps = deps, ctx = ctx, overrides = {}, gen = 0 }, Osd)
end

function Osd:_state(path)
	local s = self.ctx.session()
	if not s then
		return nil
	end
	return s:state():get(path)
end

-- OS7: every trigger lands here; a burst makes one pass.
function Osd:_trigger()
	if self.stopped then
		return
	end
	if self.running then
		self.dirty = true
		return
	end
	if self.timer then
		self.timer.cancel()
	end
	self.timer = self.deps.after(M.SETTLE_MS, function()
		self.timer = nil
		self:_pass(false)
	end)
end

function Osd:on_probe_done()
	self:_trigger()
end

function Osd:on_change(path, value)
	if path == "unit.power" then
		if value == "on" then
			self:_trigger()
		else
			-- OS9: an override lasts while the unit is on; one sent in standby waits for power-on (#30 M1)
			self.overrides = {}
		end
	elseif path == "main.input" then
		self:_trigger()
	end
end

function Osd:config_changed()
	self:_trigger()
end

local OVERRIDE = {
	INFO = { key = "info", param = "STATE" },
	VOLUME = { key = "volume", param = "MODE" },
}

function Osd:command(cmd, params)
	local o = OVERRIDE[cmd]
	if not o then
		return "refused"
	end
	local v = params and params[o.param]
	if v == M.FOLLOW then
		self.overrides[o.key] = nil
	elseif M.ITEMS[o.key].codes[v] then
		self.overrides[o.key] = v
	else
		return "refused"
	end
	self:_trigger()
	return "sent"
end

function Osd:stop()
	self.stopped = true
	self.gen = self.gen + 1
	if self.timer then
		self.timer.cancel()
	end
	if self.retry then
		self.retry.cancel()
	end
	self.timer, self.retry = nil, nil
end

-- m6 (#31): "Source's own" only chooses which input shows its own volume bar once the receiver's bar is set; while
-- Volume OSD is "Leave as set" (and no Programming VOLUME override), it does nothing. Says so.
function M.own_note(cfg, overrides)
	if cfg.volume or (overrides and overrides.volume) then
		return ""
	end
	local names = {}
	for _, s in ipairs(inputs.SOURCES) do
		if cfg.own[s.code] then
			names[#names + 1] = s.name
		end
	end
	if #names == 0 then
		return ""
	end
	return "; Volume OSD on " .. table.concat(names, ", ") .. " has no effect while Volume OSD is " .. M.LEAVE
end

local function status_of(values)
	local parts = {}
	for _, key in ipairs(M.ORDER) do
		local item = M.ITEMS[key]
		local v = values[key]
		parts[#parts + 1] = item.name .. " " .. (v and item.labels[v.value] or (v and tostring(v.value)) or "n/a")
	end
	return table.concat(parts, ", ")
end

-- May this pass still touch the receiver? (checked before it starts and before every write, #30 M2)
function Osd:_may_act()
	return not self.ctx.blocked() and self:_state("unit.power") == "on"
end

-- OS8: read the three menus, write what differs, then read again (verify) and show and publish only what was
-- read. `verify`: a pass that only reads, after one that wrote (OS3: a write is never proof).
function Osd:_pass(is_retry, verify)
	if self.stopped or self.running then
		return
	end
	if self.retry and not is_retry then
		self.retry.cancel()
		self.retry = nil
	end
	if self.ctx.blocked() then
		self.deps.log.info("osd: not applied while the identity check refuses commands")
		return
	end
	if self:_state("unit.power") ~= "on" then
		return -- power-on triggers a pass anyway (OS7)
	end
	local wanted = M.wanted(self.ctx.config(), self:_state("main.input"), self.overrides)
	self.running = true
	self.gen = self.gen + 1
	local gen = self.gen
	local web = self.ctx.web
	local host = web:host() -- one address for the whole pass (#30 M2)
	local values = {}
	local wrote = false

	local function done(err, code, what)
		if gen ~= self.gen then
			return
		end
		self.running = false
		if err then
			-- FU9: a good status stays when a later pass fails; the error shows only while none was ever read, or when
			-- Setup Lock is on (that one does not pass by itself, and the owner must act on it)
			if not self.shown_good or code == websetup.LOCKED then
				self.ctx.show((what or "Not read") .. ": " .. err)
			end
			self.deps.log.info("osd: " .. err)
			if not is_retry and code ~= 423 and not self.stopped then
				self.retry = self.deps.after(M.RETRY_MS, function()
					self.retry = nil
					self:_pass(true)
				end)
			end
		elseif wrote then
			self.verify_next = true -- read back before showing anything (OS3)
			self.dirty = true
		else
			self.shown_good = true
			self.ctx.show(status_of(values) .. M.own_note(self.ctx.config(), self.overrides))
			for _, key in ipairs({ "info", "volume" }) do
				local v = values[key]
				if v and M.ITEMS[key].labels[v.value] then
					self.ctx.publish(key, M.ITEMS[key].labels[v.value])
				end
			end
			if verify then
				for _, key in ipairs(M.ORDER) do
					local code_wanted = M.ITEMS[key].codes[wanted[key] or ""]
					local v = values[key]
					if code_wanted and v and v.writable and v.value ~= code_wanted then
						self.deps.log.info("osd: the receiver did not keep " .. M.ITEMS[key].name .. " " .. wanted[key])
					end
				end
			end
		end
		if self.dirty and not self.stopped then
			self.dirty = false
			if self.verify_next then
				self.verify_next = false
				self.timer = self.deps.after(M.VERIFY_MS, function()
					self.timer = nil
					self:_pass(true, true)
				end)
			else
				self:_trigger()
			end
		end
	end

	local writes = {}
	local function write(i)
		local key = writes[i]
		if not key then
			return done(nil)
		end
		if not self:_may_act() then
			return done(nil) -- standby or the identity gate came in during the pass
		end
		local item = M.ITEMS[key]
		local code = item.codes[wanted[key]]
		web:set(item.menu, item.ctype, item.parent, item.leaf, code, function(ok, err, status)
			if gen ~= self.gen then
				return
			end
			if not ok then
				return done(err, status, "Not written")
			end
			wrote = true
			self.deps.log.info("osd: " .. item.name .. " set to " .. wanted[key])
			write(i + 1)
		end, host)
	end

	local function read(i)
		local m = M.MENUS[i]
		if not m then
			if not verify then
				for _, key in ipairs(M.ORDER) do
					local v = values[key]
					local code = M.ITEMS[key].codes[wanted[key] or ""]
					if code and v and v.writable and v.value ~= code then
						writes[#writes + 1] = key
					end
				end
			end
			return write(1)
		end
		web:get(m[1], m[2], function(ok, body, status)
			if gen ~= self.gen then
				return
			end
			if not ok then
				return done(body, status)
			end
			for _, key in ipairs(M.ORDER) do
				local item = M.ITEMS[key]
				if item.menu == m[1] and item.ctype == m[2] then
					local value, writable = websetup.leaf(body, item.parent, item.leaf)
					if value ~= nil then
						values[key] = { value = value, writable = writable }
					end
				end
			end
			read(i + 1)
		end, host)
	end
	read(1)
end

return M
