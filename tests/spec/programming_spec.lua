-- RealAVR: specs of the Programming surface at run time (dn.programming). Copyright 2026 Cory Fair. Apache-2.0.
-- Contract: docs/stage3-design.md section 4: every command row (parameters to wire or route, out of range to
-- nothing sent), every variable (state change to variable and event, unchanged to nothing, the silent connect
-- read to nothing, the end of it to one set), the conditionals, and the runtime wrappers.

local fake_c4 = require("helpers.fake_c4")

local SURROUND_STUB
SURROUND_STUB = {
	MODES = {
		{ id = 21619, name = "Dolby Digital", wire = "DOLBY DIGITAL" },
		{ id = 30001, name = "Dolby Atmos", wire = "DOLBY ATMOS" },
		{ id = 21606, name = "Stereo", wire = "STEREO" },
	},
	resolve = function(text)
		for _, m in ipairs(SURROUND_STUB.MODES) do
			if m.wire == text then
				return m
			end
		end
		return nil
	end,
	by_name = function(name)
		for _, m in ipairs(SURROUND_STUB.MODES) do
			if m.name == name then
				return m
			end
		end
		return nil
	end,
}

-- A session that records what Programming hands it, with a real state behind it.
local function stub_session(state)
	local s = { calls = {}, link = "connected" }
	function s.state()
		return state
	end
	function s.link_state()
		return s.link
	end
	function s.set(_, cmd, meta, path, expected)
		s.calls[#s.calls + 1] = { how = "set", cmd = cmd, meta = meta, path = path, expected = expected }
	end
	function s.send(_, cmd, meta)
		s.calls[#s.calls + 1] = { how = "send", cmd = cmd, meta = meta }
	end
	return s
end

local function stub_target(name, log)
	return {
		command = function(_, cmd, params)
			log[#log + 1] = { target = name, command = cmd, params = params }
			return "sent"
		end,
		set_half = function(_, z, half)
			log[#log + 1] = { target = name, zone = z, half = half }
			return "sent"
		end,
	}
end

describe("dn.programming", function()
	local surface, programming, parser, state_mod
	local prog, session, st, routes, vars, silent_log

	local function setup()
		package.loaded["dn.surround"] = SURROUND_STUB
		package.loaded["dn.surface"] = nil
		package.loaded["dn.programming"] = nil
		surface = require("dn.surface")
		programming = require("dn.programming")
		parser = require("dn.parser")
		state_mod = require("dn.state")
		st = state_mod.new()
		session = stub_session(st)
		routes = {}
		silent_log = {}
		vars = { adds = {}, sets = {}, fires = {} }
		local rt = {
			add = function(name, value, kind, read_only)
				vars.adds[#vars.adds + 1] = { name = name, value = value, type = kind, read_only = read_only }
			end,
			set = function(name, value)
				vars.sets[#vars.sets + 1] = { name = name, value = value }
			end,
			fire = function(id)
				vars.fires[#vars.fires + 1] = id
			end,
		}
		local deps = {
			log = {
				info = function(m)
					silent_log[#silent_log + 1] = m
				end,
				debug = function() end,
			},
		}
		local targets = {
			avproxy = stub_target("avproxy", routes),
			sound = stub_target("sound", routes),
			tuner = stub_target("tuner", routes),
			osd = stub_target("osd", routes),
		}
		prog = programming.new(deps, session, targets, rt)
		prog:init()
	end

	before_each(setup)

	-- What the session does with a line: parse, apply, and (outside the silent read) report a change.
	local function feed(line, notify)
		local ev = parser.parse(line)
		local changed, path = st:apply(ev)
		if changed and notify then
			prog:on_change(path, st:get(path))
		end
	end

	local function put(path, value, notify)
		local node = st
		local parts = {}
		for part in path:gmatch("[^.]+") do
			parts[#parts + 1] = part
		end
		for i = 1, #parts - 1 do
			node = node[parts[i]]
		end
		node[parts[#parts]] = value
		if notify then
			prog:on_change(path, value)
		end
	end

	local function value_of(name)
		local last
		for _, s in ipairs(vars.sets) do
			if s.name == name then
				last = s.value
			end
		end
		return last
	end

	local function count(list, pred)
		local n = 0
		for _, x in ipairs(list) do
			if pred(x) then
				n = n + 1
			end
		end
		return n
	end

	local function event_id(name)
		for _, v in ipairs(surface.VARIABLES) do
			if v.name == name then
				return v.event
			end
		end
	end

	-- -------------------------------------------------------------------
	describe("init", function()
		it("adds every variable once, in table order, read-only, with its initial value", function()
			assert.are.equal(#surface.VARIABLES, #vars.adds)
			for i, v in ipairs(surface.VARIABLES) do
				local a = vars.adds[i]
				assert.are.equal(v.name, a.name)
				assert.are.equal(v.initial, a.value)
				assert.are.equal(v.type, a.type)
				assert.is_true(a.read_only)
			end
			assert.are.equal(0, #vars.sets)
			assert.are.equal(0, #vars.fires)
		end)
	end)

	-- -------------------------------------------------------------------
	describe("commands", function()
		-- S: a set with its echo; T: a send with none; R: a route; H: a set_half
		local function S(name, params, wire, path, expected)
			return { name = name, params = params, sets = { { wire, path, expected } } }
		end
		local function T(name, params, ...)
			return { name = name, params = params, sends = { ... } }
		end
		local function R(name, params, target, command, rparams)
			return { name = name, params = params, route = { target = target, command = command, params = rparams } }
		end
		local function H(name, params, zone, half)
			return { name = name, params = params, route = { target = "avproxy", zone = zone, half = half } }
		end

		local CASES = {
			R("Zone Power", { Zone = "Main", State = "On" }, "avproxy", "CONNECT_OUTPUT", { OUTPUT = 4000 }),
			R("Zone Power", { Zone = "Zone 2", State = "Off" }, "avproxy", "DISCONNECT_OUTPUT", { OUTPUT = 4001 }),
			T("Receiver Standby", {}, "PWSTANDBY"),
			S("Sleep Timer", { Zone = "Main", Minutes = "30" }, "SLP030", "settings.SLP", 30),
			S("Sleep Timer", { Zone = "Main", Minutes = "120" }, "SLP120", "settings.SLP", 120),
			S("Sleep Timer", { Zone = "Zone 2", Minutes = "Off" }, "Z2SLPOFF", "settings.Z2SLP", "OFF"),
			S("Sleep Timer", { Zone = "Zone 2", Minutes = "10" }, "Z2SLP010", "settings.Z2SLP", 10),
			S("Auto Standby", { Zone = "Main", Time = "15 min" }, "STBY15M", "settings.STBY", "15M"),
			S("Auto Standby", { Zone = "Main", Time = "Off" }, "STBYOFF", "settings.STBY", "OFF"),
			S("Auto Standby", { Zone = "Zone 2", Time = "4 h" }, "Z2STBY4H", "settings.Z2STBY", "4H"),
			S("ECO Mode", { Mode = "Auto" }, "ECOAUTO", "settings.ECO", "AUTO"),
			S("Dimmer", { Brightness = "Dark" }, "DIM DAR", "settings.DIM", "DAR"),
			T("Panel Lock", { State = "On + Volume" }, "SYPANEL+V LOCK ON"),
			T("Panel Lock", { State = "Off" }, "SYPANEL LOCK OFF"),
			T("Remote Lock", { State = "On" }, "SYREMOTE LOCK ON"),
			H("Set Volume (dB)", { Zone = "Main", dB = -34.5 }, 0, 91),
			H("Set Volume (dB)", { Zone = "Main", dB = 0 }, 0, 160),
			H("Set Volume (dB)", { Zone = "Main", dB = 18 }, 0, 196),
			H("Set Volume (dB)", { Zone = "Main", dB = "-34.7" }, 0, 91), -- snapped to the half dB
			H("Set Volume (dB)", { Zone = "Zone 2", dB = -35 }, 1, 90),
			R("Mute", { Zone = "Main", State = "Toggle" }, "avproxy", "MUTE_TOGGLE", { OUTPUT = 4000 }),
			R("Mute", { Zone = "Zone 2", State = "On" }, "avproxy", "MUTE_ON", { OUTPUT = 4001 }),
			R("Mute", { Zone = "Main", State = "Off" }, "avproxy", "MUTE_OFF", { OUTPUT = 4000 }),
			S("Quick Select Recall", { Zone = "Main", Number = 2 }, "MSQUICK2", "main.quick", 2),
			S("Quick Select Recall", { Zone = "Zone 2", Number = "4" }, "Z2QUICK4", "zone2.quick", 4),
			T("Quick Select Store", { Zone = "Main", Number = 3, Confirm = "Overwrite" }, "MSQUICK3 MEMORY"),
			T("Quick Select Store", { Zone = "Zone 2", Number = 1, Confirm = "Overwrite" }, "Z2QUICK1 MEMORY"),
			R("Set Surround Mode", { Mode = "Dolby Atmos" }, "sound", "SET_SURROUND_MODE", { SURROUND_MODE = 30001 }),
			T("Recall Sound Category", { Category = "Movie" }, "MSMOVIE"),
			T("Recall Sound Category", { Category = "Music" }, "MSMUSIC"),
			T("Recall Sound Category", { Category = "Game" }, "MSGAME"),
			T("Next Surround Mode", {}, "MSRIGHT"),
			T("Previous Surround Mode", {}, "MSLEFT"),
			S("Tone Control", { State = "On" }, "PSTONE CTRL ON", "settings.TONE CTRL", "ON"),
			R("Bass", { dB = 2 }, "sound", "SET_BASS_LEVEL", { LEVEL = 52 }),
			R("Bass", { dB = -6 }, "sound", "SET_BASS_LEVEL", { LEVEL = 44 }),
			R("Treble", { dB = 6 }, "sound", "SET_TREBLE_LEVEL", { LEVEL = 56 }),
			S("Channel Level", { Channel = "FL", dB = 0.5 }, "CVFL 505", "channels.main.FL", 0.5),
			S("Channel Level", { Channel = "SW", dB = -12 }, "CVSW 38", "channels.main.SW", -12),
			S("Channel Level", { Channel = "TML", dB = 12 }, "CVTML 62", "channels.main.TML", 12),
			S("Channel Level", { Channel = "C", dB = 0 }, "CVC 50", "channels.main.C", 0),
			T("Reset Channel Levels", {}, "CVZRL"),
			S("Subwoofer Level", { dB = -5 }, "PSSWL 45", "settings.SWL", -5),
			S("Subwoofer Level", { dB = 0.5 }, "PSSWL 505", "settings.SWL", 0.5),
			S("Center Level", { dB = 2.5 }, "PSCLV 525", "settings.CLV", 2.5),
			S("Dialog Control", { Level = 3 }, "PSDIC 03", "settings.DIC", 3),
			S("LFE Level", { dB = -5 }, "PSLFE 05", "settings.LFE", 5),
			S("LFE Level", { dB = 0 }, "PSLFE 00", "settings.LFE", 0),
			S("MultEQ", { Mode = "L/R Bypass" }, "PSMULTEQ:BYP.LR", "settings.MULTEQ", "BYP.LR"),
			S("MultEQ", { Mode = "Reference" }, "PSMULTEQ:AUDYSSEY", "settings.MULTEQ", "AUDYSSEY"),
			S("Dynamic EQ", { State = "On" }, "PSDYNEQ ON", "settings.DYNEQ", "ON"),
			S("Reference Level Offset", { dB = "10" }, "PSREFLEV 10", "settings.REFLEV", 10),
			S("Dynamic Volume", { Mode = "Heavy" }, "PSDYNVOL HEV", "settings.DYNVOL", "HEV"),
			S("Loudness Management", { State = "Off" }, "PSLOM OFF", "settings.LOM", "OFF"),
			S("Cinema EQ", { State = "On" }, "PSCINEMA EQ.ON", "settings.CINEMA EQ", "ON"),
			S("Neural:X", { State = "On" }, "PSNEURAL ON", "settings.NEURAL", "ON"),
			S("Graphic EQ", { State = "On" }, "PSGEQ ON", "settings.GEQ", "ON"),
			S("Headphone EQ", { State = "Off" }, "PSHEQ OFF", "settings.HEQ", "OFF"),
			S("Speaker Virtualizer", { State = "On" }, "PSSPV ON", "settings.SPV", "ON"),
			S("Center Spread", { State = "On" }, "PSCES ON", "settings.CES", "ON"),
			S("Dynamic Compression", { Mode = "Medium" }, "PSDRC MID", "settings.DRC", "MID"),
			S("Restorer", { Mode = "High" }, "PSRSTR HI", "settings.RSTR", "HI"),
			S("Audio Delay", { ms = 120 }, "PSDELAY 120", "settings.DELAY", 120),
			S("Audio Delay", { ms = 5 }, "PSDELAY 005", "settings.DELAY", 5),
			S("Room Size", { Size = "Medium-Large" }, "PSRSZ ML", "settings.RSZ", "ML"),
			S("Front Speakers", { Speakers = "A+B" }, "PSFRONT A+B", "settings.FRONT", "A+B"),
			T("Bluetooth Transmitter", { Mode = "Bluetooth Only" }, "BTTX ON", "BTTX BT"),
			T("Bluetooth Transmitter", { Mode = "Bluetooth + Speakers" }, "BTTX ON", "BTTX SP"),
			T("Bluetooth Transmitter", { Mode = "Off" }, "BTTX OFF"),
			S("HDMI Output", { Output = "Monitor 2" }, "VSMONI2", "settings.VSMONI", "2"),
			S("HDMI Audio Out", { Output = "TV" }, "VSAUDIO TV", "settings.VSAUDIO", "TV"),
			S("Video Processing", { Mode = "Bypass" }, "VSVPMBYP", "settings.VSVPM", "BYP"),
			S("Picture Mode", { Mode = "ISF Night" }, "PVNGT", "settings.PV", "NGT"),
			S("Video Select", { Source = "Blu-ray" }, "SVBD", "settings.SV", "BD"),
			S("Video Select", { Source = "Off" }, "SVOFF", "settings.SV", "OFF"),
			S("Video Select", { Source = "On" }, "SVON", "settings.SV", "ON"),
			S("Audio Input Mode", { Mode = "Analog" }, "SDANALOG", "settings.SD", "ANALOG"),
			S("All Zone Stereo", { State = "On" }, "MNZST ON", "settings.MNZST", "ON"),
			T("Zone 2 Follows Main", {}, "Z2SOURCE"),
			R("Tuner Band", { Band = "AM" }, "tuner", "SET_INPUT", { INPUT = 3020 }),
			R("Tuner Band", { Band = "FM" }, "tuner", "SET_INPUT", { INPUT = 3021 }),
			R("Set Info OSD", { State = "Off" }, "osd", "INFO", { STATE = "Off" }),
			R("Set Info OSD", { State = "Follow Property" }, "osd", "INFO", { STATE = "Follow Property" }),
			R("Set Volume OSD", { Mode = "Bottom" }, "osd", "VOLUME", { MODE = "Bottom" }),
			S("Tuner Preset", { Preset = 5 }, "TPAN05", "tuner.preset", 5),
			S("Tuner Preset", { Preset = 56 }, "TPAN56", "tuner.preset", 56),
			T("Tuner Preset Store", { Preset = 7, Confirm = "Overwrite" }, "TPANMEM07"),
		}

		-- Out of range or off the list: nothing goes anywhere.
		local REFUSED = {
			{ "Zone Power", { Zone = "Zone 3", State = "On" } },
			{ "Zone Power", { Zone = "Main" } },
			{ "Sleep Timer", { Zone = "Main", Minutes = "15" } },
			{ "Sleep Timer", { Zone = "Main", Minutes = "130" } },
			{ "Auto Standby", { Zone = "Main", Time = "2 h" } },
			{ "Auto Standby", { Zone = "Zone 2", Time = "15 min" } },
			{ "Auto Standby", { Zone = "Main", Time = "5 min" } },
			{ "ECO Mode", { Mode = "Max" } },
			{ "Dimmer", { Brightness = "Blinding" } },
			{ "Panel Lock", { State = "Maybe" } },
			{ "Remote Lock", { State = "Half" } },
			{ "Set Volume (dB)", { Zone = "Main", dB = 18.5 } },
			{ "Set Volume (dB)", { Zone = "Main", dB = -80.5 } },
			{ "Set Volume (dB)", { Zone = "Main", dB = "loud" } },
			{ "Mute", { Zone = "Main", State = "Maybe" } },
			{ "Quick Select Recall", { Zone = "Main", Number = 5 } },
			{ "Quick Select Recall", { Zone = "Main", Number = 0 } },
			{ "Quick Select Store", { Zone = "Main", Number = 1, Confirm = "Yes" } },
			{ "Quick Select Store", { Zone = "Main", Number = 1 } },
			{ "Set Surround Mode", { Mode = "Quadraphonic" } },
			{ "Recall Sound Category", { Category = "Sports" } },
			{ "Recall Sound Category", {} },
			{ "Tone Control", { State = "Maybe" } },
			{ "Bass", { dB = 7 } },
			{ "Bass", { dB = -7 } },
			{ "Treble", { dB = 7 } },
			{ "Channel Level", { Channel = "XX", dB = 0 } },
			{ "Channel Level", { Channel = "FL", dB = 12.5 } },
			{ "Channel Level", { Channel = "FL", dB = -12.5 } },
			{ "Subwoofer Level", { dB = 13 } },
			{ "Center Level", { dB = -13 } },
			{ "Dialog Control", { Level = 7 } },
			{ "LFE Level", { dB = -11 } },
			{ "LFE Level", { dB = 1 } },
			{ "MultEQ", { Mode = "Manual" } },
			{ "Dynamic EQ", { State = "Auto" } },
			{ "Reference Level Offset", { dB = "20" } },
			{ "Dynamic Volume", { Mode = "Extreme" } },
			{ "Loudness Management", { State = "Auto" } },
			{ "Cinema EQ", { State = "Auto" } },
			{ "Neural:X", { State = "Auto" } },
			{ "Graphic EQ", { State = "Auto" } },
			{ "Headphone EQ", { State = "Auto" } },
			{ "Speaker Virtualizer", { State = "Auto" } },
			{ "Center Spread", { State = "Auto" } },
			{ "Dynamic Compression", { Mode = "Insane" } },
			{ "Restorer", { Mode = "Auto" } },
			{ "Audio Delay", { ms = 501 } },
			{ "Audio Delay", { ms = -1 } },
			{ "Room Size", { Size = "Huge" } },
			{ "Front Speakers", { Speakers = "C" } },
			{ "Bluetooth Transmitter", { Mode = "On" } },
			{ "HDMI Output", { Output = "Monitor 3" } },
			{ "HDMI Audio Out", { Output = "Both" } },
			{ "Video Processing", { Mode = "Fast" } },
			{ "Picture Mode", { Mode = "Garish" } },
			{ "Video Select", { Source = "Phono" } },
			{ "Audio Input Mode", { Mode = "Optical" } },
			{ "All Zone Stereo", { State = "Auto" } },
			{ "Tuner Band", { Band = "DAB" } },
			{ "Set Info OSD", { State = "Auto" } },
			{ "Set Volume OSD", { Mode = "Left" } },
			{ "Tuner Preset", { Preset = 0 } },
			{ "Tuner Preset", { Preset = 57 } },
			{ "Tuner Preset Store", { Preset = 7, Confirm = "No" } },
			{ "Tuner Preset Store", { Preset = 57, Confirm = "Overwrite" } },
		}

		local function describe_case(c)
			local keys = {}
			for k, v in pairs(c.params) do
				keys[#keys + 1] = k .. "=" .. tostring(v)
			end
			table.sort(keys)
			return c.name .. " " .. table.concat(keys, " ")
		end

		local function check_case(c)
			assert.are.equal("sent", prog:execute(c.name, c.params), describe_case(c))
			if c.route then
				assert.are.equal(0, #session.calls, describe_case(c))
				assert.are.equal(1, #routes, describe_case(c))
				assert.are.same(c.route, routes[1], describe_case(c))
			else
				assert.are.equal(0, #routes, describe_case(c))
				local expected = c.sets or c.sends
				assert.are.equal(#expected, #session.calls, describe_case(c))
				for i, e in ipairs(expected) do
					local call = session.calls[i]
					if c.sets then
						assert.are.equal("set", call.how)
						assert.are.equal(e[1], call.cmd, describe_case(c))
						assert.are.equal(e[2], call.path, describe_case(c))
						assert.are.equal(e[3], call.expected, describe_case(c))
					else
						assert.are.equal("send", call.how)
						assert.are.equal(e, call.cmd, describe_case(c))
					end
					assert.are.equal(c.name, call.meta.name)
					assert.is_truthy(call.meta.key)
				end
			end
		end

		it("sends every row of the table as its parameters say", function()
			for _, c in ipairs(CASES) do
				setup()
				check_case(c)
			end
		end)

		it("has a case for every command in the surface", function()
			local seen = {}
			for _, c in ipairs(CASES) do
				seen[c.name] = true
			end
			for _, cmd in ipairs(surface.COMMANDS) do
				assert.is_true(seen[cmd.name], cmd.name .. " has no spec case")
			end
		end)

		it("sends nothing for a parameter off its list or out of range", function()
			for _, r in ipairs(REFUSED) do
				setup()
				assert.are.equal("refused", prog:execute(r[1], r[2]), r[1])
				assert.are.equal(0, #session.calls, r[1])
				assert.are.equal(0, #routes, r[1])
			end
		end)

		it("has a refused case for every command that takes a parameter", function()
			local seen = {}
			for _, r in ipairs(REFUSED) do
				seen[r[1]] = true
			end
			for _, cmd in ipairs(surface.COMMANDS) do
				if #cmd.params > 0 then
					assert.is_true(seen[cmd.name], cmd.name .. " has no refused case")
				end
			end
		end)

		it("echoes through the parser to the path and value the set waits for (D17)", function()
			for _, c in ipairs(CASES) do
				if c.sets then
					setup()
					prog:execute(c.name, c.params)
					local call = session.calls[1]
					local fresh = state_mod.new()
					local ev = parser.parse(call.cmd)
					local _, path = fresh:apply(ev)
					assert.are.equal(call.path, path, call.cmd)
					assert.are.equal(call.expected, fresh:get(path), call.cmd)
				end
			end
		end)

		it("knows a command by the exact name and answers nil for any other", function()
			assert.is_nil(prog:execute("Not A Command", {}))
			assert.is_nil(prog:execute("LUA_ACTION", { ACTION = "Reconnect" }))
		end)

		it("matches parameter names and list items without regard to case, and takes numbers as text", function()
			assert.are.equal("sent", prog:execute("Quick Select Recall", { zone = "main", NUMBER = "3" }))
			assert.are.equal("MSQUICK3", session.calls[1].cmd)
		end)

		it("keys each command so a newer one replaces a waiting older one", function()
			prog:execute("Channel Level", { Channel = "FL", dB = 1 })
			prog:execute("Channel Level", { Channel = "FR", dB = 1 })
			prog:execute("Receiver Standby", {})
			assert.are.equal("CVFL", session.calls[1].meta.key)
			assert.are.equal("CVFR", session.calls[2].meta.key)
			assert.are.equal("PW", session.calls[3].meta.key)
			assert.are.equal("power", session.calls[3].meta.kind)
		end)

		it("sends the two lines of the Bluetooth transmitter under different keys", function()
			prog:execute("Bluetooth Transmitter", { Mode = "Bluetooth Only" })
			assert.are_not.equal(session.calls[1].meta.key, session.calls[2].meta.key)
		end)

		it("sends nothing while the receiver is not connected", function()
			session.link = "lost"
			assert.are.equal("offline", prog:execute("Dimmer", { Brightness = "Dim" }))
			assert.are.equal(0, #session.calls)
		end)

		it("sends nothing and says so when a route has no target", function()
			local bare = programming.new({ log = { info = function() end } }, session, {}, {
				add = function() end, set = function() end, fire = function() end,
			})
			assert.are.equal("unavailable", bare:execute("Mute", { Zone = "Main", State = "On" }))
		end)

		it("takes its session and targets from functions too (the driver builds them later)", function()
			local late = programming.new({ log = { info = function() end } }, function()
				return session
			end, function()
				return { sound = stub_target("sound", routes) }
			end, { add = function() end, set = function() end, fire = function() end })
			assert.are.equal("sent", late:execute("Bass", { dB = 1 }))
			assert.are.equal("SET_BASS_LEVEL", routes[1].command)
			assert.are.equal("sent", late:execute("Next Surround Mode", {}))
			assert.are.equal("MSRIGHT", session.calls[1].cmd)
		end)

		it("sends nothing from a stopped surface", function()
			prog:stop()
			assert.is_nil(prog:execute("Dimmer", { Brightness = "Dim" }))
			assert.are.equal(0, #session.calls)
		end)

		it("refuses Set Surround Mode when dn.surround is missing, without raising", function()
			package.loaded["dn.surround"] = nil
			package.preload["dn.surround"] = function()
				error("missing")
			end
			local result = prog:execute("Set Surround Mode", { Mode = "Stereo" })
			package.preload["dn.surround"] = nil
			assert.are.equal("refused", result)
			assert.are.equal(0, #routes)
		end)
	end)

	-- -------------------------------------------------------------------
	describe("variables", function()
		-- { name, a = {lines}, va, b = {lines}, vb }; `direct` writes the state at a path instead of a line
		local function V(name, a, va, b, vb)
			return { name = name, a = a, va = va, b = b, vb = vb }
		end
		local function D(name, path, a, va, b, vb)
			return { name = name, direct = path, a = a, va = va, b = b, vb = vb }
		end

		local CASES = {
			V("MAIN_ZONE_POWER", "ZMON", "1", "ZMOFF", "0"),
			V("ZONE2_POWER", "Z2ON", "1", "Z2OFF", "0"),
			V("MAIN_SLEEP_TIMER", "SLP030", "30", "SLPOFF", "0"),
			V("ZONE2_SLEEP_TIMER", "Z2SLP060", "60", "Z2SLPOFF", "0"),
			V("MAIN_AUTO_STANDBY", "STBY15M", "15 min", "STBYOFF", "Off"),
			V("ZONE2_AUTO_STANDBY", "Z2STBY2H", "2 h", "Z2STBYOFF", "Off"),
			V("ECO_MODE", "ECOAUTO", "Auto", "ECOOFF", "Off"),
			V("DIMMER", "DIM BRI", "Bright", "DIM DAR", "Dark"),
			V("MAIN_VOLUME_DB", "MV455", "-34.5", "MV80", "0"),
			V("ZONE2_VOLUME_DB", "Z245", "-35", "Z280", "0"),
			V("MAIN_MUTE", "MUON", "1", "MUOFF", "0"),
			V("ZONE2_MUTE", "Z2MUON", "1", "Z2MUOFF", "0"),
			V("MAIN_QUICK_SELECT", "MSQUICK2", "2", "MSQUICK0", "0"),
			V("ZONE2_QUICK_SELECT", "Z2QUICK3", "3", "Z2QUICK1", "1"),
			V("SURROUND_MODE", "MSDOLBY DIGITAL", "DOLBY DIGITAL", "MSSTEREO", "STEREO"),
			V("TONE_CONTROL", "PSTONE CTRL ON", "1", "PSTONE CTRL OFF", "0"),
			V("BASS_DB", "PSBAS 52", "2", "PSBAS 47", "-3"),
			V("TREBLE_DB", "PSTRE 44", "-6", "PSTRE 50", "0"),
			V("SUBWOOFER_LEVEL_DB", "PSSWL 505", "0.5", "PSSWL 45", "-5"),
			D("CENTER_LEVEL_DB", "settings.CLV", 2.5, "2.5", -1, "-1"),
			V("DIALOG_CONTROL", "PSDIC 03", "3", "PSDIC 06", "6"),
			V("LFE_LEVEL_DB", "PSLFE 05", "-5", "PSLFE 00", "0"),
			V("MULTEQ", "PSMULTEQ:AUDYSSEY", "Reference", "PSMULTEQ:BYP.LR", "L/R Bypass"),
			V("DYNAMIC_EQ", "PSDYNEQ ON", "1", "PSDYNEQ OFF", "0"),
			V("REFERENCE_LEVEL_OFFSET", "PSREFLEV 10", "10", "PSREFLEV 0", "0"),
			V("DYNAMIC_VOLUME", "PSDYNVOL LIT", "Light", "PSDYNVOL HEV", "Heavy"),
			V("LOUDNESS_MANAGEMENT", "PSLOM ON", "1", "PSLOM OFF", "0"),
			V("CINEMA_EQ", "PSCINEMA EQ.ON", "1", "PSCINEMA EQ.OFF", "0"),
			V("NEURAL_X", "PSNEURAL ON", "1", "PSNEURAL OFF", "0"),
			V("GRAPHIC_EQ", "PSGEQ ON", "1", "PSGEQ OFF", "0"),
			V("HEADPHONE_EQ", "PSHEQ ON", "1", "PSHEQ OFF", "0"),
			V("SPEAKER_VIRTUALIZER", "PSSPV ON", "1", "PSSPV OFF", "0"),
			V("CENTER_SPREAD", "PSCES ON", "1", "PSCES OFF", "0"),
			V("DYNAMIC_COMPRESSION", "PSDRC MID", "Medium", "PSDRC OFF", "Off"),
			V("RESTORER", "PSRSTR HI", "High", "PSRSTR LOW", "Low"),
			V("AUDIO_DELAY_MS", "PSDELAY 120", "120", "PSDELAY 000", "0"),
			V("ROOM_SIZE", "PSRSZ ML", "Medium-Large", "PSRSZ S", "Small"),
			V("FRONT_SPEAKERS", "PSFRONT SPA", "A", "PSFRONT A+B", "A+B"),
			V("BLUETOOTH_TRANSMITTER", "BTTX SP", "Bluetooth + Speakers", "BTTX OFF", "Off"),
			V("HDMI_OUTPUT", "VSMONI1", "Monitor 1", "VSMONIAUTO", "Auto"),
			V("HDMI_AUDIO_OUT", "VSAUDIO AMP", "AVR", "VSAUDIO TV", "TV"),
			V("VIDEO_PROCESSING", "VSVPMGAME", "Game", "VSVPMMOVI", "Movie"),
			V("PICTURE_MODE", "PVMOV", "Movie", "PVNGT", "ISF Night"),
			V("VIDEO_SELECT", "SVBD", "Blu-ray", "SVOFF", "Off"),
			V("AUDIO_INPUT_MODE", "SDHDMI", "HDMI", "SDAUTO", "Auto"),
			V("ALL_ZONE_STEREO", "MNZST ON", "1", "MNZST OFF", "0"),
			D("TUNER_BAND", "tuner.band", "AM", "AM", "FM", "FM"),
			V("TUNER_PRESET", "TPAN05", "5", "TPANOFF", "0"),
			V("VOLUME_LIMIT_DB", "MVMAX 98", "18", "MVMAX 755", "-4.5"),
			V("ZONE2_AVAILABLE", "Z2ON", "1"),
			D("INFO_OSD", "osd.info", "On", "On", "Off", "Off"),
			D("VOLUME_OSD", "osd.volume", "Top", "Top", "Off", "Off"),
		}

		local function lines_of(x)
			return type(x) == "table" and x or { x }
		end

		local function set_state(c, x, notify)
			if c.direct then
				put(c.direct, x, notify)
			else
				for _, line in ipairs(lines_of(x)) do
					feed(line, notify)
				end
			end
		end

		local function sets_of(name)
			return count(vars.sets, function(s)
				return s.name == name
			end)
		end

		local function fires_of(name)
			local id = event_id(name)
			return count(vars.fires, function(f)
				return f == id
			end)
		end

		it("has a case for every variable", function()
			local seen = {}
			for _, c in ipairs(CASES) do
				seen[c.name] = true
			end
			for _, v in ipairs(surface.VARIABLES) do
				if v.name ~= "TUNER_FREQUENCY" then
					assert.is_true(seen[v.name], v.name .. " has no spec case")
				end
			end
		end)

		it("stays silent through the connect read, then sets each variable once without an event", function()
			for _, c in ipairs(CASES) do
				setup()
				set_state(c, c.a, false) -- the silent read: the session reports no change
				assert.are.equal(0, sets_of(c.name), c.name)
				prog:on_probe_done()
				assert.are.equal(c.va, value_of(c.name), c.name)
				assert.are.equal(1, sets_of(c.name), c.name)
				assert.are.equal(0, fires_of(c.name), c.name .. " fired at the first fill")
				prog:on_probe_done()
				assert.are.equal(1, sets_of(c.name), c.name .. " set twice")
			end
		end)

		it("sets the variable and fires its event once when the receiver reports a change", function()
			for _, c in ipairs(CASES) do
				if c.b ~= nil then
					setup()
					set_state(c, c.a, false)
					prog:on_probe_done()
					set_state(c, c.b, true)
					assert.are.equal(c.vb, value_of(c.name), c.name)
					assert.are.equal(1, fires_of(c.name), c.name)
					-- the same report again: no change, no set, no event
					local before = sets_of(c.name)
					set_state(c, c.b, true)
					assert.are.equal(before, sets_of(c.name), c.name)
					assert.are.equal(1, fires_of(c.name), c.name)
				end
			end
		end)

		it("fires only the variable that changed", function()
			feed("PSDYNEQ ON", false)
			feed("PSLOM ON", false)
			prog:on_probe_done()
			feed("PSDYNEQ OFF", true)
			assert.are.same({ event_id("DYNAMIC_EQ") }, vars.fires)
		end)

		it("fills a Web Setup value silently the first time, then fires on a change (#28, on_local)", function()
			prog:on_probe_done()
			st.osd.info = "On"
			prog:on_local("osd.info")
			assert.are.equal("On", value_of("INFO_OSD"))
			assert.are.equal(0, fires_of("INFO_OSD"))
			st.osd.info = "Off"
			prog:on_local("osd.info")
			assert.are.equal("Off", value_of("INFO_OSD"))
			assert.are.equal(1, fires_of("INFO_OSD"))
			prog:on_probe_done() -- a reconnect leaves the value as it was
			assert.are.equal(1, fires_of("INFO_OSD"))
		end)

		it("leaves a variable at its initial value while the receiver has not said anything", function()
			prog:on_probe_done()
			assert.are.equal(0, #vars.sets)
			assert.are.equal(0, #vars.fires)
		end)

		it("does not set a variable from an unmapped report it cannot read", function()
			feed("PSSWL 00", false) -- the subwoofer is off: no dB to show
			prog:on_probe_done()
			assert.are.equal(0, sets_of("SUBWOOFER_LEVEL_DB"))
		end)

		it("passes a receiver word it has no label for through as it is", function()
			feed("PSMULTEQ:MANUAL", false)
			prog:on_probe_done()
			assert.are.equal("MANUAL", value_of("MULTEQ"))
		end)

		it("fires for a change that happened while the link was down (a later connect read)", function()
			feed("MUOFF", false)
			prog:on_probe_done()
			feed("MUON", false) -- reported during the next silent read
			prog:on_probe_done()
			assert.are.equal("1", value_of("MAIN_MUTE"))
			assert.are.equal(1, fires_of("MAIN_MUTE"))
		end)

		it("shows the tuner frequency of either band", function()
			put("tuner.freq", 10570, false)
			put("tuner.band", "FM", false)
			prog:on_probe_done()
			assert.are.equal("FM 105.70", value_of("TUNER_FREQUENCY"))
			put("tuner.band", "AM", false)
			put("tuner.freq", 1010, true)
			assert.are.equal("AM 1010", value_of("TUNER_FREQUENCY"))
			assert.are.equal(1, fires_of("TUNER_FREQUENCY"))
		end)

		it("does not show a band with the other band's frequency between the two lines (FU10, #23)", function()
			put("tuner.freq", 10570, false)
			put("tuner.band", "FM", false)
			prog:on_probe_done()
			put("tuner.band", "AM", true) -- the band line first: the frequency is still FM's
			assert.are.equal("FM 105.70", value_of("TUNER_FREQUENCY"))
			assert.are.equal(0, fires_of("TUNER_FREQUENCY"))
			put("tuner.freq", 1010, true)
			assert.are.equal("AM 1010", value_of("TUNER_FREQUENCY"))
			assert.are.equal(1, fires_of("TUNER_FREQUENCY"))
		end)

		it("keeps a PV or SD line that is not a mode out of Picture Mode and Audio Input Mode (FU10)", function()
			feed("PVMOV", false)
			feed("SDHDMI", false)
			prog:on_probe_done()
			for _, line in ipairs({ "PVCN 050", "PVBR 050", "PVENH 06", "SDARC", "SDEARC" }) do
				feed(line, true)
			end
			assert.are.equal("Movie", value_of("PICTURE_MODE"))
			assert.are.equal("HDMI", value_of("AUDIO_INPUT_MODE"))
			assert.are.equal(0, fires_of("PICTURE_MODE") + fires_of("AUDIO_INPUT_MODE"))
		end)

		it("does nothing for a session that was stopped during the connect read (FU10)", function()
			feed("MUON", false)
			function session.is_stopped()
				return true
			end
			prog:on_probe_done()
			assert.are.equal(0, #vars.sets)
			assert.are.equal(0, #vars.fires)
			session.is_stopped = nil
			prog:on_probe_done()
			assert.are.equal("1", value_of("MAIN_MUTE"))
		end)

		it("fills a variable the connect read never answered without an event when it first appears (FU10)", function()
			-- a receiver in standby at connect: no answers; it powers on and the re-read answers all at once
			prog:on_probe_done()
			for _, line in ipairs({ "MUOFF", "PSDYNEQ ON", "PSLOM ON", "ECOAUTO" }) do
				feed(line, true)
			end
			assert.are.equal(0, #vars.fires)
			assert.are.equal("1", value_of("DYNAMIC_EQ"))
			feed("PSDYNEQ OFF", true) -- the next change is a change
			assert.are.same({ event_id("DYNAMIC_EQ") }, vars.fires)
		end)

		it("follows a band change that only a TFAN line reports (review M3)", function()
			feed("TMANFM", false)
			feed("TFAN010570", false)
			prog:on_probe_done()
			assert.are.equal("FM", value_of("TUNER_BAND"))
			feed("TFAN101000", true) -- AM, reported as tuner.freq only
			assert.are.equal("AM", value_of("TUNER_BAND"))
			assert.are.equal(1, fires_of("TUNER_BAND"))
		end)

		it("shows nothing of the frequency without a band", function()
			put("tuner.freq", 10570, false)
			prog:on_probe_done()
			assert.is_nil(value_of("TUNER_FREQUENCY"))
		end)

		it("ignores a path no variable reads, and a stopped surface", function()
			prog:on_change("channels.main.FL", 1)
			assert.are.equal(0, #vars.sets)
			feed("ZMON", false)
			prog:stop()
			prog:on_probe_done()
			prog:on_change("main.power", "on")
			assert.are.equal(0, #vars.sets)
		end)

		it("does not set or fire anything because a command was sent (D3)", function()
			prog:execute("Dimmer", { Brightness = "Dim" })
			prog:execute("Zone Power", { Zone = "Main", State = "On" })
			assert.are.equal(0, #vars.sets)
			assert.are.equal(0, #vars.fires)
		end)

		it("waits for a session", function()
			local early = programming.new({ log = { info = function() end } }, function()
				return nil
			end, {}, { add = function() end, set = function() end, fire = function() end })
			early:on_probe_done()
			early:on_change("main.power", "on")
		end)
	end)

	-- -------------------------------------------------------------------
	describe("conditionals", function()
		local function seed(lines)
			for _, l in ipairs(lines) do
				feed(l, false)
			end
			prog:on_probe_done()
		end

		it("answers a BOOL conditional from the variable and the text it is asked with", function()
			seed({ "PSDYNEQ ON" })
			assert.is_true(prog:test("DYNAMIC_EQ", { VALUE = "On" }))
			assert.is_false(prog:test("DYNAMIC_EQ", { VALUE = "Off" }))
			feed("PSDYNEQ OFF", true)
			assert.is_false(prog:test("DYNAMIC_EQ", { VALUE = "On" }))
			assert.is_true(prog:test("DYNAMIC_EQ", { VALUE = "Off" }))
			assert.is_false(prog:test("DYNAMIC_EQ", { VALUE = "Maybe" }))
		end)

		it("uses the true and false text of its own variable", function()
			seed({ "Z2ON" })
			assert.is_true(prog:test("ZONE2_AVAILABLE", { VALUE = "Yes" }))
			assert.is_false(prog:test("ZONE2_AVAILABLE", { VALUE = "No" }))
		end)

		it("is false for a LIST logic it does not handle, and EQUAL when none is given (FU10)", function()
			seed({ "ECOAUTO" })
			for _, logic in ipairs({ "LESS_THAN", "GREATER_THAN", "LESS_THAN_OR_EQUAL", "bogus" }) do
				assert.is_false(prog:test("ECO_MODE", { VALUE = "Auto", LOGIC = logic }), logic)
				assert.is_false(prog:test("ECO_MODE", { VALUE = "Off", LOGIC = logic }), logic)
			end
			assert.is_true(prog:test("ECO_MODE", { VALUE = "Auto" }))
		end)

		it("answers a LIST conditional by EQUAL and NOT_EQUAL", function()
			seed({ "ECOAUTO" })
			assert.is_true(prog:test("ECO_MODE", { VALUE = "Auto", LOGIC = "EQUAL" }))
			assert.is_false(prog:test("ECO_MODE", { VALUE = "Off", LOGIC = "EQUAL" }))
			assert.is_true(prog:test("ECO_MODE", { VALUE = "Off", LOGIC = "NOT_EQUAL" }))
			assert.is_false(prog:test("ECO_MODE", { VALUE = "Auto", LOGIC = "NOT_EQUAL" }))
		end)

		it("compares a numeric list variable as text", function()
			seed({ "PSREFLEV 10" })
			assert.is_true(prog:test("REFERENCE_LEVEL_OFFSET", { VALUE = "10", LOGIC = "EQUAL" }))
			assert.is_false(prog:test("REFERENCE_LEVEL_OFFSET", { VALUE = "5", LOGIC = "EQUAL" }))
		end)

		it("asks the surround list by its names while the variable holds the receiver's text", function()
			seed({ "MSDOLBY DIGITAL" })
			assert.are.equal("DOLBY DIGITAL", value_of("SURROUND_MODE"))
			assert.is_true(prog:test("SURROUND_MODE", { VALUE = "Dolby Digital", LOGIC = "EQUAL" }))
			assert.is_false(prog:test("SURROUND_MODE", { VALUE = "Stereo", LOGIC = "EQUAL" }))
			assert.is_true(prog:test("SURROUND_MODE", { VALUE = "Stereo", LOGIC = "NOT_EQUAL" }))
		end)

		it("says false both ways for a surround text it cannot name", function()
			seed({ "MSSOMETHING NEW" })
			assert.is_false(prog:test("SURROUND_MODE", { VALUE = "Stereo", LOGIC = "EQUAL" }))
			assert.is_false(prog:test("SURROUND_MODE", { VALUE = "Stereo", LOGIC = "NOT_EQUAL" }))
		end)

		it("says false for a variable the receiver has not answered", function()
			assert.is_false(prog:test("DYNAMIC_EQ", { VALUE = "On" }))
			assert.is_false(prog:test("DYNAMIC_EQ", { VALUE = "Off" }))
			assert.is_false(prog:test("ECO_MODE", { VALUE = "Auto", LOGIC = "NOT_EQUAL" }))
		end)

		it("answers nil for a name that is not one of ours", function()
			assert.is_nil(prog:test("SOMETHING_ELSE", { VALUE = "On" }))
		end)

		it("has a test for every conditional", function()
			for _, c in ipairs(surface.CONDITIONALS) do
				local params = c.type == "BOOL" and { VALUE = c.true_text } or { VALUE = surface.items(c)[1], LOGIC = "EQUAL" }
				assert.is_boolean(prog:test(c.name, params), c.name)
			end
		end)
	end)

	-- -------------------------------------------------------------------
	describe("runtime wrappers", function()
		local fake

		before_each(function()
			fake = fake_c4.install({})
			package.loaded["dn.runtime"] = nil
		end)

		after_each(function()
			fake_c4.uninstall(fake)
		end)

		it("adds, sets and fires through the C4 calls, recorded by the fake", function()
			local rt = require("dn.runtime").variables()
			rt.add("MAIN_MUTE", "0", "BOOL", true)
			rt.set("MAIN_MUTE", "1")
			rt.fire(7)
			assert.are.equal(1, #fake.variable_adds)
			assert.are.equal("MAIN_MUTE", fake.variable_adds[1].name)
			assert.are.equal("BOOL", fake.variable_adds[1].type)
			assert.is_true(fake.variable_adds[1].read_only)
			assert.are.same({ { name = "MAIN_MUTE", value = "1" } }, {
				{ name = fake.variable_sets[1].name, value = fake.variable_sets[1].value },
			})
			assert.are.equal("1", fake.variables.MAIN_MUTE)
			assert.are.equal(1, #fake.fired_ids)
			assert.are.equal(7, fake.fired_ids[1].id)
		end)

		it("runs the whole surface against the fake runtime", function()
			package.loaded["dn.surround"] = SURROUND_STUB
			package.loaded["dn.surface"] = nil
			package.loaded["dn.programming"] = nil
			local rt = require("dn.runtime").variables()
			local p = require("dn.programming").new({ log = { info = function() end } }, session, {}, rt)
			p:init()
			assert.are.equal(#surface.VARIABLES, #fake.variable_adds)
			feed("PSLOM OFF", false)
			p:on_probe_done()
			feed("PSLOM ON", false)
			p:on_probe_done()
			assert.are.equal("1", fake.variables.LOUDNESS_MANAGEMENT)
			assert.are.equal(1, #fake.fired_ids)
		end)
	end)
end)
