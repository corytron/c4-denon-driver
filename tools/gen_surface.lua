-- RealAVR: writes the Programming surface into driver.xml (stage3-design 4.1).
-- Copyright 2026 Cory Fair. Apache-2.0.
--
-- Usage (from anywhere): lua5.1 tools/gen_surface.lua [--check]
-- Rewrites only the lines between the marker pairs
--   <!-- surface:commands -->, <!-- surface:events -->, <!-- surface:conditionals -->
-- and their closing <!-- /surface:... --> lines in src/realavr_x2600h/driver.xml, from dn.surface.
-- --check writes nothing and exits 1 when the file is not what it would write (2 on any other failure).
-- XML shapes: docs-driverworks-xml 35_commands_xml, 40_events_xml, 25_conditionals_xml; the parameter
-- types are LIST, RANGED_INTEGER and RANGED_FLOAT of fundamentals 9_commands.

-- luacheck: globals arg

local script_dir = (arg and arg[0] or ""):match("^(.*)/[^/]*$") or "."
local src_dir = script_dir .. "/../src/realavr_x2600h"
package.path = src_dir .. "/?.lua;" .. package.path

local XML_PATH = src_dir .. "/driver.xml"

local function fail(msg)
	io.stderr:write("gen_surface: " .. msg .. "\n")
	os.exit(2)
end

local function escape(s)
	return (tostring(s):gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"):gsub('"', "&quot;"))
end

local function number_text(n)
	if n == math.floor(n) then
		return string.format("%d", n)
	end
	return tostring(n)
end

-- tiny writer: lines at a depth, tabs added to the marker's own indent
local function writer(indent)
	local lines = {}
	local depth = 0
	local w = {}
	function w.open(tag)
		lines[#lines + 1] = indent .. string.rep("\t", depth) .. "<" .. tag .. ">"
		depth = depth + 1
	end
	function w.close(tag)
		depth = depth - 1
		lines[#lines + 1] = indent .. string.rep("\t", depth) .. "</" .. tag .. ">"
	end
	function w.leaf(tag, text)
		lines[#lines + 1] = indent .. string.rep("\t", depth) .. "<" .. tag .. ">" .. escape(text) .. "</" .. tag .. ">"
	end
	function w.lines()
		return lines
	end
	return w
end

local function build(surface)
	local out = {}

	local c = writer("")
	c.open("commands")
	for _, cmd in ipairs(surface.COMMANDS) do
		c.open("command")
		c.leaf("name", cmd.name)
		c.leaf("description", cmd.description)
		c.leaf("sort_order", cmd.sort_order)
		if #cmd.params > 0 then
			c.open("params")
			for _, def in ipairs(cmd.params) do
				c.open("param")
				c.leaf("name", def.name)
				c.leaf("type", def.type)
				if def.type == "LIST" then
					c.open("items")
					for _, item in ipairs(surface.items(def)) do
						c.leaf("item", item)
					end
					c.close("items")
				else
					c.leaf("minimum", number_text(def.min))
					c.leaf("maximum", number_text(def.max))
				end
				c.close("param")
			end
			c.close("params")
		end
		c.close("command")
	end
	c.close("commands")
	out.commands = c.lines()

	local e = writer("")
	e.open("events")
	for _, ev in ipairs(surface.EVENTS) do
		e.open("event")
		e.leaf("id", ev.id)
		e.leaf("name", ev.name)
		e.leaf("description", ev.description)
		e.leaf("sort_order", ev.sort_order)
		e.close("event")
	end
	e.close("events")
	out.events = e.lines()

	local k = writer("")
	k.open("conditionals")
	for _, cond in ipairs(surface.CONDITIONALS) do
		k.open("conditional")
		k.leaf("id", cond.id)
		k.leaf("name", cond.name)
		k.leaf("type", cond.type)
		k.leaf("condition_statement", cond.statement)
		k.leaf("description", cond.description)
		if cond.type == "BOOL" then
			k.leaf("true_text", cond.true_text)
			k.leaf("false_text", cond.false_text)
		else
			k.open("items")
			for _, item in ipairs(surface.items(cond)) do
				k.leaf("item", item)
			end
			k.close("items")
		end
		k.leaf("sort_order", cond.sort_order)
		k.close("conditional")
	end
	k.close("conditionals")
	out.conditionals = k.lines()
	return out
end

local function read_lines(path)
	local f, err = io.open(path, "rb")
	if not f then
		fail("cannot read " .. path .. ": " .. tostring(err))
	end
	local text = f:read("*a")
	f:close()
	local lines = {}
	for line in (text .. "\n"):gmatch("(.-)\r?\n") do
		lines[#lines + 1] = line
	end
	-- the split above adds one empty line for the final newline
	if lines[#lines] == "" then
		lines[#lines] = nil
	end
	return lines
end

local function main()
	local check = arg and arg[1] == "--check"
	local ok, surface = pcall(require, "dn.surface")
	if not ok then
		fail("cannot load dn.surface: " .. tostring(surface))
	end
	local built_ok, blocks = pcall(build, surface)
	if not built_ok then
		fail(tostring(blocks))
	end
	-- the surround_modes capability (D20, stage3-design 2.1), one mode a line, from dn.surround
	local sok, surround = pcall(require, "dn.surround")
	if not sok then
		fail("cannot load dn.surround: " .. tostring(surround))
	end
	local modes = {}
	for _, m in ipairs(surround.NAVIGATOR) do
		modes[#modes + 1] = "<surround_mode><id>" .. m.id .. "</id><name>" .. escape(m.name) .. "</name></surround_mode>"
	end
	blocks.surround = modes

	local lines = read_lines(XML_PATH)
	local out = {}
	local i = 1
	local seen = {}
	while i <= #lines do
		local line = lines[i]
		local indent, name = line:match("^(%s*)<!%-%- surface:(%a+) %-%->%s*$")
		out[#out + 1] = line
		-- other surface:* markers (the capability's surround list) belong to other tools
		if name and blocks[name] then
			local close = "<!-- /surface:" .. name .. " -->"
			local j = i + 1
			while j <= #lines and lines[j]:match("^%s*(.-)%s*$") ~= close do
				j = j + 1
			end
			if j > #lines then
				fail("no closing marker for surface:" .. name)
			end
			for _, l in ipairs(blocks[name]) do
				out[#out + 1] = (l == "" and "" or indent .. l)
			end
			seen[name] = true
			i = j
		else
			i = i + 1
		end
	end
	for name in pairs(blocks) do
		if not seen[name] then
			fail("marker surface:" .. name .. " not found in driver.xml")
		end
	end

	local text = table.concat(out, "\n") .. "\n"
	local f = io.open(XML_PATH, "rb")
	local old = f:read("*a")
	f:close()
	if text == old then
		return
	end
	if check then
		io.stderr:write("gen_surface: driver.xml is stale: run lua5.1 tools/gen_surface.lua\n")
		os.exit(1)
	end
	local w, err = io.open(XML_PATH, "wb")
	if not w then
		fail("cannot write " .. XML_PATH .. ": " .. tostring(err))
	end
	w:write(text)
	w:close()
	print("gen_surface: wrote " .. XML_PATH)
end

main()
