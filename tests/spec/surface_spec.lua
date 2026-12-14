-- RealAVR: specs of the Programming surface data (dn.surface). Copyright 2026 Cory Fair. Apache-2.0.
-- Contract: docs/stage3-design.md section 4. These check the table's shape, the frozen order and the
-- derived events and conditionals; dn.programming_spec checks what the rows do.

local SURROUND_STUB
SURROUND_STUB = {
	MODES = {
		{ id = 21619, name = "Dolby Digital", wire = "DOLBY DIGITAL" },
		{ id = 30001, name = "Dolby Atmos", wire = "DOLBY ATMOS" },
	},
	by_name = function(name)
		for _, m in ipairs(SURROUND_STUB.MODES) do
			if m.name == name then
				return m
			end
		end
	end,
}

local PARAM_TYPES = { LIST = true, RANGED_INTEGER = true, RANGED_FLOAT = true }
local VARIABLE_TYPES = { BOOL = true, NUMBER = true, FLOAT = true, STRING = true }

describe("dn.surface", function()
	local surface

	before_each(function()
		package.loaded["dn.surround"] = SURROUND_STUB
		package.loaded["dn.surface"] = nil
		surface = require("dn.surface")
	end)

	local function unique(list, key)
		local seen = {}
		for _, row in ipairs(list) do
			local k = key(row)
			assert.is_nil(seen[k], "duplicate " .. tostring(k))
			seen[k] = true
		end
	end

	describe("commands", function()
		it("has unique names, in a stable order", function()
			unique(surface.COMMANDS, function(c)
				return c.name
			end)
			assert.are.equal(55, #surface.COMMANDS)
			assert.are.equal("Zone Power", surface.COMMANDS[1].name)
			assert.are.equal("Receiver Standby", surface.COMMANDS[2].name)
			assert.are.equal("Tuner Preset Store", surface.COMMANDS[52].name)
			assert.are.equal("Set Volume OSD", surface.COMMANDS[54].name)
			assert.are.equal("Recall Sound Category", surface.COMMANDS[#surface.COMMANDS].name)
			for i, c in ipairs(surface.COMMANDS) do
				assert.are.equal(i - 1, c.sort_order)
			end
		end)

		it("describes every parameter in a type Composer supports", function()
			for _, c in ipairs(surface.COMMANDS) do
				assert.is_string(c.description)
				local names = {}
				for _, def in ipairs(c.params) do
					assert.is_true(PARAM_TYPES[def.type], c.name .. " " .. def.name)
					assert.is_nil(names[def.name], c.name .. " repeats " .. def.name)
					names[def.name] = true
					if def.type == "LIST" then
						local items = surface.items(def)
						assert.is_true(#items > 0, c.name .. " " .. def.name)
						unique(items, function(i)
							return i
						end)
					else
						assert.is_number(def.min)
						assert.is_number(def.max)
						assert.is_true(def.min < def.max)
					end
				end
				-- the description names every parameter once (PARAM1 .. PARAMn)
				for i = 1, #c.params do
					assert.is_truthy(c.description:find("PARAM" .. i, 1, true), c.name)
				end
			end
		end)

		it("gives every row exactly one way to run", function()
			for _, c in ipairs(surface.COMMANDS) do
				local r = c.run
				if r.target then
					assert.is_nil(r.wire, c.name)
					assert.is_true(r.target == "avproxy" or r.target == "sound" or r.target == "tuner"
						or r.target == "osd", c.name)
					assert.is_true(r.half ~= nil or type(r.command) == "function", c.name)
				else
					assert.is_function(r.wire, c.name)
					assert.is_truthy(r.key, c.name)
					assert.are.equal(r.path ~= nil, r.expected ~= nil, c.name .. ": path and expected go together")
				end
			end
		end)

		it("lists the surround modes lazily, by name", function()
			local def
			for _, c in ipairs(surface.COMMANDS) do
				if c.name == "Set Surround Mode" then
					def = c.params[1]
				end
			end
			assert.are.same({ "Dolby Digital", "Dolby Atmos" }, surface.items(def))
		end)

		it("fails clearly when dn.surround is missing", function()
			package.loaded["dn.surround"] = nil
			package.preload["dn.surround"] = function()
				error("module 'dn.surround' not found")
			end
			local def = { items = function()
				return surface.surround().MODES
			end }
			local ok, err = pcall(surface.items, def)
			package.preload["dn.surround"] = nil
			assert.is_false(ok)
			assert.is_truthy(tostring(err):find("dn.surround is not available", 1, true))
		end)
	end)

	describe("variables", function()
		it("has unique names, valid types and a formatter each", function()
			unique(surface.VARIABLES, function(v)
				return v.name
			end)
			assert.are.equal(53, #surface.VARIABLES)
			for i, v in ipairs(surface.VARIABLES) do
				assert.is_true(VARIABLE_TYPES[v.type], v.name)
				assert.is_true(#v.paths > 0, v.name)
				assert.is_function(v.fmt, v.name)
				assert.is_string(v.initial)
				assert.are.equal(i, v.event)
			end
		end)

		it("keeps the order frozen at 1.0", function()
			local names = {}
			for _, v in ipairs(surface.VARIABLES) do
				names[#names + 1] = v.name
			end
			assert.are.same({ "MAIN_ZONE_POWER", "ZONE2_POWER", "MAIN_SLEEP_TIMER", "ZONE2_SLEEP_TIMER" },
				{ names[1], names[2], names[3], names[4] })
			assert.are.equal("SURROUND_MODE", names[15])
			assert.are.equal("TUNER_FREQUENCY", names[51])
			assert.are.same({ "INFO_OSD", "VOLUME_OSD" }, { names[52], names[53] })
		end)

		it("gives BOOL initial 0, NUMBER and FLOAT 0, STRING empty", function()
			for _, v in ipairs(surface.VARIABLES) do
				assert.are.equal(v.type == "STRING" and "" or "0", v.initial, v.name)
			end
		end)

		it("reads every path as a state path the parser and state produce", function()
			local state = require("dn.state")
			local st = state.new()
			for _, v in ipairs(surface.VARIABLES) do
				for _, path in ipairs(v.paths) do
					assert.is_nil(st:get(path), path) -- a fresh state knows nothing, and the path is accepted
					assert.is_truthy(path:match("^%w+%."), path)
				end
			end
		end)
	end)

	describe("events", function()
		it("has one event per variable, numbered from 1 in table order", function()
			assert.are.equal(#surface.VARIABLES, #surface.EVENTS)
			unique(surface.EVENTS, function(e)
				return e.name
			end)
			for i, e in ipairs(surface.EVENTS) do
				assert.are.equal(i, e.id)
				assert.are.equal(surface.VARIABLES[i].name, e.variable)
				assert.are.equal(surface.VARIABLES[i].label .. " Changed", e.name)
				assert.is_truthy(e.description:find("NAME", 1, true))
				assert.are.equal(i - 1, e.sort_order)
			end
			assert.are.equal("Surround Mode Changed", surface.EVENTS[15].name)
		end)
	end)

	describe("conditionals", function()
		it("has a BOOL per BOOL variable and a LIST per list variable", function()
			local bool, lists = 0, 0
			unique(surface.CONDITIONALS, function(c)
				return c.name
			end)
			for i, c in ipairs(surface.CONDITIONALS) do
				assert.are.equal(i - 1, c.id)
				assert.is_truthy(c.description:find("NAME", 1, true))
				if c.type == "BOOL" then
					bool = bool + 1
					assert.is_string(c.true_text)
					assert.is_string(c.false_text)
				else
					assert.are.equal("LIST", c.type)
					lists = lists + 1
					assert.is_true(#surface.items(c) > 0)
				end
			end
			assert.are.equal(15, bool)
			assert.are.equal(22, lists)
			assert.are.equal(37, #surface.CONDITIONALS)
		end)

		it("names each one after its variable", function()
			local by_name = {}
			for _, v in ipairs(surface.VARIABLES) do
				by_name[v.name] = v
			end
			for _, c in ipairs(surface.CONDITIONALS) do
				assert.is_truthy(by_name[c.variable])
				assert.are.equal(c.variable, c.name)
			end
		end)
	end)
end)
