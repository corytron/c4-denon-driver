-- RealAVR: the Programming surface at run time: commands, variables, events, conditionals.
-- Copyright 2026 Cory Fair. Apache-2.0.
--
-- Contract: docs/stage3-design.md section 4 and docs/design.md D3, D7, D19. The data is dn.surface.
-- SDK (read-only docs): fundamentals 9_commands/_1-COMMANDS.md (parameter types), 10_conditionals
-- (_4-USINGTHETESTCONDITIONFUNCTION.md: TestCondition(name, tParams) for BOOL and LIST, VALUE and LOGIC),
-- 12.5_Events; API 36_variable/_1-AddVariable.md (variables are added in OnDriverInit, read-only flag),
-- _7-SetVariable.md (not in OnDriverInit), 7_event/_4-FireEventByID.md.
--
-- programming.new(deps, session, targets, vars):
--   deps     {log}; session  a dn.session, or a function returning the current one (nil: none yet);
--   targets  {avproxy=, sound=, tuner=} or a function returning it. Each target has :command(cmd, params)
--            -> result; avproxy also :set_half(zone, half). (dn.avproxy's own :command takes the binding
--            first: the driver hands in an adapter that fills it in.)
--   vars     {add(name, value, type, read_only), set(name, value), fire(event_id)} (dn.runtime.variables()).
-- Methods: :init() (OnDriverInit), :execute(name, params), :test(name, params), :on_change(path, value),
--   :on_local(path),
--   :on_probe_done(), :stop().
--
-- D3: a variable or event changes only because the receiver said so (on_change, on_probe_done), never when
-- a command is sent. The first fill after a connect is silent: an event needs a value the variable already
-- had from the receiver (so a driver restart does not fire 50 events); a later live change fires.

local surface = require("dn.surface")

local M = {}

local COMMANDS = {}
for _, c in ipairs(surface.COMMANDS) do
	COMMANDS[c.name] = c
end

local VARIABLES = {}
local BY_PATH = {}
for _, v in ipairs(surface.VARIABLES) do
	VARIABLES[v.name] = v
	for _, path in ipairs(v.paths) do
		BY_PATH[path] = BY_PATH[path] or {}
		table.insert(BY_PATH[path], v)
	end
end

local CONDITIONALS = {}
for _, c in ipairs(surface.CONDITIONALS) do
	CONDITIONALS[c.name] = c
end

local function round(x)
	return math.floor(x + 0.5)
end

local function resolve(x)
	if type(x) == "function" then
		return x()
	end
	return x
end

-- Parameter lookup by name, then without regard to case.
local function pget(params, name)
	if type(params) ~= "table" then
		return nil
	end
	if params[name] ~= nil then
		return params[name]
	end
	local want = name:lower()
	for k, v in pairs(params) do
		if tostring(k):lower() == want then
			return v
		end
	end
	return nil
end

-- One parameter against its definition: the converted value, or nil and why.
local function convert(def, raw)
	if raw == nil then
		return nil, "missing"
	end
	if def.type == "LIST" then
		local ok, items = pcall(surface.items, def)
		if not ok then
			return nil, tostring(items)
		end
		local text = tostring(raw)
		for _, item in ipairs(items) do
			if item == text then
				return item
			end
		end
		local lower = text:lower()
		for _, item in ipairs(items) do
			if item:lower() == lower then
				return item
			end
		end
		return nil, "not one of the list"
	end
	local n = tonumber(raw)
	if n == nil then
		return nil, "not a number"
	end
	if def.type == "RANGED_INTEGER" then
		n = round(n)
	elseif def.step then
		n = round((n - def.min) / def.step) * def.step + def.min
	end
	if n < def.min or n > def.max then
		return nil, "out of range"
	end
	return n
end

local Programming = {}
Programming.__index = Programming

function M.new(deps, session, targets, vars)
	return setmetatable({
		deps = deps,
		session_ref = session,
		targets_ref = targets,
		vars = vars,
		values = {}, -- variable name -> the value string last set
		seeded = {}, -- variable name -> true once the receiver has given it a value
		stopped = false,
	}, Programming)
end

function Programming:_info(msg)
	self.deps.log.info("programming: " .. msg)
end

function Programming:_session()
	return resolve(self.session_ref)
end

-- ---------------------------------------------------------------------
-- variables

-- OnDriverInit: add every variable, in table order (Composer programming follows the order), read-only.
function Programming:init()
	for _, v in ipairs(surface.VARIABLES) do
		self.vars.add(v.name, v.initial, v.type, true)
		self.values[v.name] = v.initial
	end
end

-- Recompute one variable from the receiver's state. `fire` says whether a change of value is an event.
function Programming:_refresh(v, st, fire_if_seeded)
	local value = v.fmt(function(path)
		return st:get(path)
	end)
	if value == nil then
		return
	end
	local was = self.values[v.name]
	local seeded = self.seeded[v.name]
	self.seeded[v.name] = true
	if value == was then
		return
	end
	self.values[v.name] = value
	self.vars.set(v.name, value)
	if not fire_if_seeded or seeded then
		self.vars.fire(v.event)
	end
end

-- A state change (the session reports it only outside the silent connect read).
function Programming:on_change(path)
	if self.stopped then
		return
	end
	local list = BY_PATH[path]
	local session = self:_session()
	if not list or not session then
		return
	end
	local st = session:state()
	for _, v in ipairs(list) do
		-- FU10 (#23 m4): the first value a variable ever gets is silent, here too. A receiver in standby at connect
		-- leaves most of them unanswered; its power-on read then fills them, and that is not a change.
		self:_refresh(v, st, true)
	end
end

-- A value read outside the telnet session (the Web Setup, #28): like on_change, but the first fill of a
-- variable is silent (D3).
function Programming:on_local(path)
	if self.stopped then
		return
	end
	local list = BY_PATH[path]
	local session = self:_session()
	if not list or not session then
		return
	end
	local st = session:state()
	for _, v in ipairs(list) do
		self:_refresh(v, st, true)
	end
end

-- The connect read is over: every variable gets the receiver's answer once.
function Programming:on_probe_done()
	if self.stopped then
		return
	end
	local session = self:_session()
	if not session then
		return
	end
	-- FU10 (#23 m3): a session stopped during the connect read ends that read from stop(); what it holds is half
	-- read, so nothing is filled or fired from it.
	if session.is_stopped and session:is_stopped() then
		return
	end
	local st = session:state()
	for _, v in ipairs(surface.VARIABLES) do
		self:_refresh(v, st, true)
	end
end

function Programming:stop()
	self.stopped = true
end

-- ---------------------------------------------------------------------
-- conditionals

-- TestCondition(name, tParams) -> boolean for one of ours, nil for a name that is not.
-- BOOL: VALUE is the true or false text. LIST: VALUE is an item, LOGIC EQUAL (also when absent) or NOT_EQUAL; any
-- other LOGIC is false.
-- A variable the receiver has not answered yet is neither one thing nor the other: false.
function Programming:test(name, params)
	local c = CONDITIONALS[name]
	if not c then
		return nil
	end
	if not self.seeded[name] then
		return false
	end
	local v = VARIABLES[name]
	local current = self.values[name]
	local value = pget(params, "VALUE")
	if c.type == "BOOL" then
		if value == v.true_text then
			return current == "1"
		elseif value == v.false_text then
			return current == "0"
		end
		return false
	end
	if c.current then
		local ok, shown = pcall(c.current, current)
		current = ok and shown or nil
	end
	if current == nil then
		return false
	end
	local equal = current == tostring(value)
	-- FU10 (#23 m6): a LIST has EQUAL and NOT_EQUAL here; any other operator is not understood, so it is false
	local logic = pget(params, "LOGIC")
	if logic == "NOT_EQUAL" then
		return not equal
	elseif logic == nil or logic == "EQUAL" then
		return equal
	end
	return false
end

-- ---------------------------------------------------------------------
-- commands

local function field(x, p)
	if type(x) == "function" then
		return x(p)
	end
	return x
end

function Programming:_connected(session)
	return session ~= nil and not self.stopped and session:link_state() == "connected"
end

function Programming:_run_wire(cmd, p)
	local run = cmd.run
	local wire, why = run.wire(p)
	if wire == nil then
		self:_info(cmd.name .. " not sent: " .. tostring(why or "no wire string"))
		return "refused"
	end
	local session = self:_session()
	if not self:_connected(session) then
		self:_info(cmd.name .. " not sent: the receiver is not connected")
		return "offline"
	end
	local strings = type(wire) == "table" and wire or { wire }
	local key = field(run.key, p)
	for i, s in ipairs(strings) do
		local last = i == #strings
		local meta = {
			kind = run.kind or "set",
			key = last and key or (tostring(key) .. ":" .. i),
			name = cmd.name,
		}
		if last and run.path then
			session:set(s, meta, field(run.path, p), field(run.expected, p))
		else
			session:send(s, meta)
		end
	end
	return "sent"
end

function Programming:_run_route(cmd, p)
	local run = cmd.run
	local targets = resolve(self.targets_ref) or {}
	local target = targets[run.target]
	if not target then
		self:_info(cmd.name .. " not sent: no " .. tostring(run.target) .. " route")
		return "unavailable"
	end
	if run.half then
		local z, half = run.half(p)
		return target:set_half(z, half) or "sent"
	end
	local params = run.params and run.params(p) or {}
	if params == nil then
		self:_info(cmd.name .. " not sent: no matching value")
		return "refused"
	end
	return target:command(run.command(p), params) or "sent"
end

-- ExecuteCommand(name, tParams): nil when `name` is not a Programming command, else what happened:
-- "sent" (or the route's own answer), "refused" (a parameter outside its list or range: nothing sent),
-- "offline", "unavailable".
function Programming:execute(name, params)
	local cmd = COMMANDS[name]
	if not cmd or self.stopped then
		return nil
	end
	local p = {}
	for _, def in ipairs(cmd.params) do
		local value, why = convert(def, pget(params, def.name))
		if value == nil then
			self:_info(name .. " refused: " .. def.name .. " " .. tostring(why))
			return "refused"
		end
		p[def.name] = value
	end
	if cmd.run.target then
		return self:_run_route(cmd, p)
	end
	return self:_run_wire(cmd, p)
end

return M
