-- RealAVR: end-to-end specs of the sound side of the receiver proxy (surround, bass, treble)
-- through dn.session, the fake runtime and the fake receiver.
-- Copyright 2026 Cory Fair. Apache-2.0.
--
-- Contract: docs/stage3-design.md section 2.2 (every row of the command table and the notifications).
-- All time is the virtual clock.

local fake_c4 = require("helpers.fake_c4")
local fake_receiver = require("helpers.fake_receiver")

local MODULES = {
	"dn.log", "dn.runtime", "dn.session", "dn.link", "dn.queue", "dn.parser", "dn.state",
	"dn.surround", "dn.sound",
}

local CONNECT_MS = 15000
local MOVIE, DIRECT, STEREO = 21630, 21618, 21606

describe("dn.sound", function()
	local fake, rcv, session, sound, notes, mark, refusals

	-- every mode of the list is selectable, plus two the list does not know
	local function all_modes()
		local out = {}
		for _, m in ipairs(require("dn.surround").MODES) do
			out[#out + 1] = m.wire
		end
		out[#out + 1] = "WIDE SCREEN"
		out[#out + 1] = "DSD DIRECT"
		return out
	end

	local function setup(prep)
		for _, m in ipairs(MODULES) do
			package.loaded[m] = nil
		end
		fake = fake_c4.install({})
		rcv = fake_receiver.new(fake.clock, { surround_modes = all_modes() })
		fake:attach_receiver(rcv)
		if prep then
			prep(rcv)
		end
		notes = {}
		local deps = fake.deps()
		local hooks = {}
		refusals = {}
		hooks.on_refused = function(name)
			refusals[#refusals + 1] = name
		end
		session = require("dn.session").new(deps, require("dn.runtime").net(), hooks)
		sound = require("dn.sound").new(deps, session, function(binding, command, params)
			notes[#notes + 1] = { binding = binding, command = command, params = params }
		end)
		hooks.on_change = function(path, value)
			sound:on_change(path, value)
		end
		hooks.on_probe_done = function()
			sound:on_probe_done()
		end
		rawset(_G, "ReceivedFromNetwork", function(_, _, d)
			session:data(d)
		end)
		rawset(_G, "OnConnectionStatusChanged", function(_, _, st)
			session:status(st == "ONLINE")
		end)
		session:start()
	end

	local function advance(ms)
		fake.clock:advance(ms)
	end

	local function reset()
		notes = {}
		mark = #rcv:log()
	end

	local function connect(prep)
		setup(prep)
		advance(CONNECT_MS)
		assert.are.equal("connected", session:link_state())
		reset()
	end

	local function writes()
		local out = {}
		for i = mark + 1, #rcv:log() do
			local e = rcv:log()[i]
			if e.dir == "rx" and not e.line:match("%?$") then
				out[#out + 1] = e.line
			end
		end
		return out
	end

	local function cmd(name, params)
		return sound:command(name, params or {})
	end

	local function named(command)
		local out = {}
		for _, n in ipairs(notes) do
			if n.command == command then
				out[#out + 1] = n.params
			end
		end
		return out
	end

	-- send a command, let the queue and the echo run, return the writes
	local function run(name, params)
		local r = cmd(name, params)
		advance(2000)
		return r, writes()
	end

	after_each(function()
		if sound then
			sound:stop()
		end
		if session then
			session:stop()
		end
		rawset(_G, "ReceivedFromNetwork", nil)
		rawset(_G, "OnConnectionStatusChanged", nil)
		fake_c4.uninstall(fake)
		sound, session = nil, nil
	end)

	describe("what is not a sound command", function()
		it("returns nil", function()
			connect()
			assert.is_nil(cmd("SET_VOLUME_LEVEL", { LEVEL = 30 }))
			assert.is_nil(cmd("SET_INPUT"))
			assert.is_nil(cmd("SOMETHING_ELSE"))
		end)
	end)

	describe("SET_SURROUND_MODE", function()
		it("sends MS<wire> and notifies the mode the receiver then reports", function()
			connect()
			local r, w = run("SET_SURROUND_MODE", { SURROUND_MODE = MOVIE, OUTPUT = 4000 })
			assert.are.equal("sent", r)
			assert.are.same({ "MSMOVIE" }, w)
			assert.are.same({ { SURROUND_MODE = MOVIE, OUTPUT = 4000 } }, named("SURROUND_MODE_CHANGED"))
			assert.are.equal(5001, notes[1].binding)
		end)

		it("takes the parameter name in any case or spelling", function()
			connect()
			assert.are.equal("sent", cmd("SET_SURROUND_MODE", { SurroundMode = MOVIE }))
			advance(2000)
			assert.are.equal("sent", cmd("SET_SURROUND_MODE", { ["surround mode"] = DIRECT }))
			advance(2000)
			assert.are.same({ "MSMOVIE", "MSDIRECT" }, writes())
		end)

		it("takes the id as text", function()
			connect()
			assert.are.equal("sent", cmd("SET_SURROUND_MODE", { SURROUND_MODE = "21630" }))
			advance(2000)
			assert.are.same({ "MSMOVIE" }, writes())
		end)

		it("accepts no OUTPUT, 4000 and 2000 as the main zone", function()
			connect()
			for _, p in ipairs({ {}, { OUTPUT = 4000 }, { OUTPUT = 2000 }, { OutputBindingID = 4000 } }) do
				p.SURROUND_MODE = DIRECT
				assert.are.equal("sent", cmd("SET_SURROUND_MODE", p))
				advance(2000)
			end
		end)

		it("ignores another output and logs it", function()
			connect()
			local r, w = run("SET_SURROUND_MODE", { SURROUND_MODE = MOVIE, OUTPUT = 4001 })
			assert.are.equal("ignored", r)
			assert.are.same({}, w)
			assert.are.same({}, notes)
			local logged = false
			for _, l in ipairs(fake.logs) do
				if l.level == "info" and l.msg:find("main zone only") then
					logged = true
				end
			end
			assert.is_true(logged)
		end)

		it("refuses an unknown id and a missing one", function()
			connect()
			local r, w = run("SET_SURROUND_MODE", { SURROUND_MODE = 12 })
			assert.are.equal("refused", r)
			assert.are.same({}, w)
			assert.are.equal("refused", cmd("SET_SURROUND_MODE", {}))
			assert.are.equal("refused", cmd("SET_SURROUND_MODE"))
			advance(2000)
			assert.are.same({}, writes())
		end)

		it("does not wait for an echo of Movie, Music, Game or Auto: the receiver reports a decoder (review M1)", function()
			connect(function(r)
				r.modes = { "STEREO", "DOLBY DIGITAL", "DIRECT" }
			end)
			for _, id in ipairs({ 21630, 21631, 21632, 21633 }) do
				assert.are.equal("sent", cmd("SET_SURROUND_MODE", { SURROUND_MODE = id }))
			end
			advance(8000)
			assert.are.same({}, refusals)
		end)

		it("still waits for the echo of a named mode, and names it when it does not come", function()
			connect(function(r)
				r.modes = { "STEREO", "DOLBY DIGITAL" }
			end)
			assert.are.equal("sent", cmd("SET_SURROUND_MODE", { SURROUND_MODE = 21618 }))
			advance(8000)
			assert.are.equal(1, #refusals)
		end)
	end)

	describe("PULSE_SUR_UP", function()
		it("sends MSRIGHT and notifies the mode the receiver moves to", function()
			connect(function(r)
				r:front_panel("MSMOVIE")
			end)
			local r, w = run("PULSE_SUR_UP", { OUTPUT = 4000 })
			assert.are.equal("sent", r)
			assert.are.same({ "MSRIGHT" }, w)
			local n = named("SURROUND_MODE_CHANGED")
			assert.are.equal(1, #n)
			assert.are.equal(require("dn.surround").by_id(n[1].SURROUND_MODE).wire, "MUSIC")
		end)

		it("is ignored for another zone", function()
			connect()
			local r, w = run("PULSE_SUR_UP", { OUTPUT = 4001 })
			assert.are.equal("ignored", r)
			assert.are.same({}, w)
		end)
	end)

	describe("bass and treble set", function()
		local TONES = {
			{ name = "bass", set = "SET_BASS_LEVEL", wire = "PSBAS", note = "BASS_LEVEL_CHANGED" },
			{ name = "treble", set = "SET_TREBLE_LEVEL", wire = "PSTRE", note = "TREBLE_LEVEL_CHANGED" },
		}
		for _, t in ipairs(TONES) do
			describe(t.name, function()
				it("turns the tone control on first, then sets the level, and notifies", function()
					connect()
					local r, w = run(t.set, { LEVEL = 52, OUTPUT = 4000 })
					assert.are.equal("sent", r)
					assert.are.same({ "PSTONE CTRL ON", t.wire .. " 52" }, w)
					assert.are.same({ { LEVEL = 52, OUTPUT = 4000 } }, named(t.note))
				end)

				it("does not turn the tone control on again when the receiver says it is on", function()
					connect(function(r)
						r:front_panel("PSTONE CTRL ON")
					end)
					local _, w = run(t.set, { LEVEL = 47 })
					assert.are.same({ t.wire .. " 47" }, w)
					assert.are.same({ { LEVEL = 47, OUTPUT = 4000 } }, named(t.note))
				end)

				it("sends half steps in the receiver's text", function()
					connect(function(r)
						r:front_panel("PSTONE CTRL ON")
					end)
					local _, w = run(t.set, { LEVEL = 52.5 })
					assert.are.same({ t.wire .. " 525" }, w)
					assert.are.equal(52.5, named(t.note)[1].LEVEL)
				end)

				it("clamps to 44..56", function()
					connect(function(r)
						r:front_panel("PSTONE CTRL ON")
					end)
					local _, w = run(t.set, { LEVEL = 99 })
					assert.are.same({ t.wire .. " 56" }, w)
					reset()
					_, w = run(t.set, { LEVEL = 0 })
					assert.are.same({ t.wire .. " 44" }, w)
				end)

				it("takes the parameter name in any case and a number as text", function()
					connect(function(r)
						r:front_panel("PSTONE CTRL ON")
					end)
					local _, w = run(t.set, { level = "53" })
					assert.are.same({ t.wire .. " 53" }, w)
				end)

				it("refuses a missing or non-numeric level", function()
					connect()
					assert.are.equal("refused", cmd(t.set, {}))
					assert.are.equal("refused", cmd(t.set, { LEVEL = "high" }))
					advance(2000)
					assert.are.same({}, writes())
				end)

				it("ignores another zone", function()
					connect()
					local r, w = run(t.set, { LEVEL = 52, OUTPUT = 4001 })
					assert.are.equal("ignored", r)
					assert.are.same({}, w)
				end)
			end)
		end
	end)

	describe("bass and treble pulses", function()
		local TONES = {
			{ name = "bass", up = "PULSE_BASS_UP", down = "PULSE_BASS_DOWN", wire = "PSBAS", key = "BAS",
				note = "BASS_LEVEL_CHANGED" },
			{ name = "treble", up = "PULSE_TREBLE_UP", down = "PULSE_TREBLE_DOWN", wire = "PSTRE", key = "TRE",
				note = "TREBLE_LEVEL_CHANGED" },
		}
		for _, t in ipairs(TONES) do
			describe(t.name, function()
				local function tone_on(r)
					r:front_panel("PSTONE CTRL ON")
				end

				it("steps up by 1 dB from the last known level", function()
					connect(function(r)
						tone_on(r)
						r:front_panel(t.wire .. " 52")
					end)
					local r, w = run(t.up, {})
					assert.are.equal("sent", r)
					assert.are.same({ t.wire .. " 53" }, w)
					assert.are.same({ { LEVEL = 53, OUTPUT = 4000 } }, named(t.note))
				end)

				it("steps down by 1 dB", function()
					connect(tone_on)
					local r, w = run(t.down, {})
					assert.are.equal("sent", r)
					assert.are.same({ t.wire .. " 49" }, w)
					assert.are.same({ { LEVEL = 49, OUTPUT = 4000 } }, named(t.note))
				end)

				it("turns the tone control on first when it is not on", function()
					connect()
					local _, w = run(t.up, {})
					assert.are.same({ "PSTONE CTRL ON", t.wire .. " 51" }, w)
				end)

				it("two pulses before the echo go from the level asked for", function()
					connect(tone_on)
					cmd(t.up, {})
					cmd(t.up, {})
					advance(2000)
					local w = writes()
					assert.are.equal(t.wire .. " 52", w[#w])
				end)

				it("sends nothing at the top or bottom of the range", function()
					connect(function(r)
						tone_on(r)
						r:front_panel(t.wire .. " 56")
					end)
					local r, w = run(t.up, {})
					assert.are.equal("ignored", r)
					assert.are.same({}, w)
					r, w = run(t.down, {})
					assert.are.equal("sent", r)
					assert.are.same({ t.wire .. " 55" }, w)
				end)

				it("sends UP or DOWN when the level is not known", function()
					connect(tone_on)
					session:state().settings[t.key] = nil
					local _, w = run(t.up, {})
					assert.are.same({ t.wire .. " UP" }, w)
					reset()
					session:state().settings[t.key] = nil
					_, w = run(t.down, {})
					assert.are.same({ t.wire .. " DOWN" }, w)
				end)

				it("START is one step, STOP sends nothing", function()
					connect(tone_on)
					local r, w = run("START_" .. t.name:upper() .. "_UP", {})
					assert.are.equal("sent", r)
					assert.are.same({ t.wire .. " 51" }, w)
					reset()
					r, w = run("STOP_" .. t.name:upper() .. "_UP", {})
					assert.are.equal("ignored", r)
					assert.are.same({}, w)
					r, w = run("START_" .. t.name:upper() .. "_DOWN", {})
					assert.are.equal("sent", r)
					assert.are.same({ t.wire .. " 50" }, w)
					reset()
					r, w = run("STOP_" .. t.name:upper() .. "_DOWN", {})
					assert.are.equal("ignored", r)
					assert.are.same({}, w)
				end)

				it("ignores another zone", function()
					connect(tone_on)
					local r, w = run(t.up, { OUTPUT = 4001 })
					assert.are.equal("ignored", r)
					assert.are.same({}, w)
				end)
			end)
		end
	end)

	describe("notifications (D3)", function()
		it("follows the receiver: a front-panel mode change notifies", function()
			connect()
			rcv:front_panel("MSDIRECT")
			advance(500)
			assert.are.same({ { SURROUND_MODE = DIRECT, OUTPUT = 4000 } }, named("SURROUND_MODE_CHANGED"))
		end)

		it("follows the receiver: front-panel bass and treble notify in receiver numbers", function()
			connect()
			rcv:front_panel("PSBAS 48")
			rcv:front_panel("PSTRE 545")
			advance(500)
			assert.are.same({ { LEVEL = 48, OUTPUT = 4000 } }, named("BASS_LEVEL_CHANGED"))
			assert.are.same({ { LEVEL = 54.5, OUTPUT = 4000 } }, named("TREBLE_LEVEL_CHANGED"))
		end)

		it("sends no mode notification for a mode that is not in the list", function()
			connect()
			rcv:front_panel("MSWIDE SCREEN")
			advance(500)
			assert.are.same({}, named("SURROUND_MODE_CHANGED"))
			assert.are.equal("WIDE SCREEN", session:state():get("main.surround"))
		end)

		it("resolves an alias report", function()
			connect()
			rcv:front_panel("MSDSD DIRECT")
			advance(500)
			assert.are.same({ { SURROUND_MODE = DIRECT, OUTPUT = 4000 } }, named("SURROUND_MODE_CHANGED"))
		end)

		it("sends nothing when the receiver refuses a set", function()
			connect()
			rcv:set_greyed("MS", true)
			rcv:set_greyed("BAS", true)
			run("SET_SURROUND_MODE", { SURROUND_MODE = MOVIE })
			run("SET_BASS_LEVEL", { LEVEL = 55 })
			assert.are.same({}, notes)
		end)

		it("sends nothing during the silent connect read, then the whole set once (K30)", function()
			setup(function(r)
				r:front_panel("MSMOVIE")
				r:front_panel("PSBAS 53")
				r:front_panel("PSTRE 47")
			end)
			advance(CONNECT_MS)
			assert.are.same({ { SURROUND_MODE = MOVIE, OUTPUT = 4000 } }, named("SURROUND_MODE_CHANGED"))
			assert.are.same({ { LEVEL = 53, OUTPUT = 4000 } }, named("BASS_LEVEL_CHANGED"))
			assert.are.same({ { LEVEL = 47, OUTPUT = 4000 } }, named("TREBLE_LEVEL_CHANGED"))
			assert.are.equal(3, #notes)
		end)

		it("tells the mode and levels again on a second probe_done", function()
			connect()
			sound:on_probe_done()
			assert.are.equal(1, #named("SURROUND_MODE_CHANGED"))
			assert.are.equal(1, #named("BASS_LEVEL_CHANGED"))
			assert.are.equal(1, #named("TREBLE_LEVEL_CHANGED"))
			assert.are.equal(STEREO, named("SURROUND_MODE_CHANGED")[1].SURROUND_MODE)
		end)
	end)

	describe("link and stop", function()
		it("sends nothing while the receiver is not connected", function()
			setup()
			assert.are_not.equal("connected", session:link_state())
			assert.are.equal("ignored", cmd("SET_SURROUND_MODE", { SURROUND_MODE = MOVIE }))
			assert.are.equal("ignored", cmd("SET_BASS_LEVEL", { LEVEL = 52 }))
			assert.are.equal("ignored", cmd("PULSE_TREBLE_UP", {}))
		end)

		it("is silent after stop", function()
			connect()
			sound:stop()
			assert.are.equal("ignored", cmd("SET_BASS_LEVEL", { LEVEL = 52 }))
			rcv:front_panel("MSDIRECT")
			advance(500)
			assert.are.same({}, notes)
			assert.are.same({}, writes())
		end)
	end)
end)
