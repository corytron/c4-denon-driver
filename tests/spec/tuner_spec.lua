-- RealAVR: end-to-end specs of the tuner proxy through dn.session, the fake runtime and the fake receiver.
-- Copyright 2026 Cory Fair. Apache-2.0.
--
-- Contract: docs/stage3-design.md section 3 (every row of the 3.2 table, 3.1 frequency format).
-- All time is the virtual clock.

local fake_c4 = require("helpers.fake_c4")
local fake_receiver = require("helpers.fake_receiver")

local MODULES = {
	"dn.log", "dn.runtime", "dn.session", "dn.link", "dn.queue", "dn.parser", "dn.state", "dn.tuner",
}

local CONNECT_MS = 15000

describe("dn.tuner", function()
	local fake, rcv, session, tuner, notes, mark

	local function setup(rcv_opts, prep)
		for _, m in ipairs(MODULES) do
			package.loaded[m] = nil
		end
		fake = fake_c4.install({})
		rcv = fake_receiver.new(fake.clock, rcv_opts or {})
		fake:attach_receiver(rcv)
		if prep then
			prep(rcv)
		end
		notes = {}
		local deps = fake.deps()
		local hooks = {}
		local runtime = require("dn.runtime")
		session = require("dn.session").new(deps, runtime.net(), hooks)
		tuner = require("dn.tuner").new(deps, session, function(binding, command, params)
			notes[#notes + 1] = { binding = binding, command = command, params = params }
		end)
		hooks.on_change = function(path, value)
			tuner:on_change(path, value)
		end
		hooks.on_probe_done = function()
			tuner:on_probe_done()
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

	-- Connect, then read the tuner state the way the probe will (the receiver's answers go to state).
	local function connect(rcv_opts, prep)
		setup(rcv_opts, prep)
		advance(CONNECT_MS)
		assert.are.equal("connected", session:link_state())
		session:send("TMAN?", { kind = "query" })
		session:send("TFAN?", { kind = "query" })
		session:send("TPAN?", { kind = "query" })
		advance(5000) -- the connect read, spaced by the queue, is over before the spec starts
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
		return tuner:command(name, params or {})
	end

	local function tuned(band, value)
		return session:state():get("tuner.band") == band and session:state():get("tuner.freq") == value
	end

	after_each(function()
		if tuner then
			tuner:stop()
		end
		if session then
			session:stop()
		end
		rawset(_G, "ReceivedFromNetwork", nil)
		rawset(_G, "OnConnectionStatusChanged", nil)
		fake_c4.uninstall(fake)
		tuner, session = nil, nil
	end)

	-- -----------------------------------------------------------------
	-- SET_CHANNEL

	describe("SET_CHANNEL", function()
		local rows = {
			{ name = "FM in MHz with a point", params = { CHANNEL = "105.7" }, wire = { "TFAN010570" },
				band = "FM", value = 10570 },
			{ name = "FM integer 10 kHz", params = { CHANNEL = 9630 }, wire = { "TFAN009630" },
				band = "FM", value = 9630 },
			{ name = "AM in kHz, band switched first", params = { CHANNEL = "1010" },
				wire = { "TMANAM", "TFAN101000" }, band = "AM", value = 1010 },
			{ name = "BANDTYPE AMBand wins over the guess", params = { CHANNEL = "1100", BANDTYPE = "AMBand" },
				wire = { "TMANAM", "TFAN110000" }, band = "AM", value = 1100 },
			{ name = "BANDTYPE FM with whole MHz", params = { CHANNEL = "96", BANDTYPE = "FM" },
				wire = { "TFAN009600" }, band = "FM", value = 9600 },
			{ name = "parameter names in any case", params = { channel = "98.1", bandtype = "FMBand" },
				wire = { "TFAN009810" }, band = "FM", value = 9810 },
		}
		for _, row in ipairs(rows) do
			do
				it("tunes " .. row.name, function()
					connect()
					assert.are.equal("sent", cmd("SET_CHANNEL", row.params))
					advance(3000)
					assert.are.same(row.wire, writes())
					assert.is_true(tuned(row.band, row.value))
				end)
			end
		end

		it("does not send the band when it already matches", function()
			connect()
			cmd("SET_CHANNEL", { CHANNEL = "1010" })
			advance(1500)
			reset()
			cmd("SET_CHANNEL", { CHANNEL = "1200" })
			advance(1500)
			assert.are.same({ "TFAN120000" }, writes())
		end)

		local bad = {
			{ "text", { CHANNEL = "abc" } },
			{ "no channel", {} },
			{ "FM too low", { CHANNEL = "80.1" } },
			{ "FM too high", { CHANNEL = "108.5" } },
			{ "AM too high", { CHANNEL = "1800", BANDTYPE = "AM" } },
			{ "integer between the bands", { CHANNEL = "3000" } },
		}
		for _, row in ipairs(bad) do
			it("refuses " .. row[1], function()
				connect()
				assert.are.equal("refused", cmd("SET_CHANNEL", row[2]))
				advance(1500)
				assert.are.same({}, writes())
			end)
		end

		it("coalesces a burst to the newest frequency", function()
			connect()
			cmd("SET_CHANNEL", { CHANNEL = "98.1" })
			cmd("SET_CHANNEL", { CHANNEL = "99.1" })
			cmd("SET_CHANNEL", { CHANNEL = "100.1" })
			advance(2000)
			assert.is_true(tuned("FM", 10010))
		end)
	end)

	-- -----------------------------------------------------------------
	-- steps, presets, input

	describe("steps and presets", function()
		it("TUNE_UP and TUNE_DOWN send TFANUP and TFANDOWN", function()
			connect()
			assert.are.equal("sent", cmd("TUNE_UP"))
			advance(500)
			assert.are.equal("sent", cmd("TUNE_DOWN"))
			advance(500)
			assert.are.same({ "TFANUP", "TFANDOWN" }, writes())
			assert.is_true(tuned("FM", 8750))
		end)

		it("takes the PULSE_ forms of the tune steps", function()
			connect()
			assert.are.equal("sent", cmd("PULSE_TUNE_UP"))
			assert.are.equal("sent", cmd("PULSE_TUNE_DOWN"))
			advance(500)
			assert.are.same({ "TFANUP", "TFANDOWN" }, writes())
		end)

		it("steps are not coalesced", function()
			connect()
			cmd("TUNE_UP")
			cmd("TUNE_UP")
			cmd("TUNE_UP")
			advance(1000)
			assert.are.same({ "TFANUP", "TFANUP", "TFANUP" }, writes())
			assert.is_true(tuned("FM", 8810))
		end)

		local walks = {
			{ "PULSE_CH_UP", "TPANUP" }, { "PULSE_CH_DOWN", "TPANDOWN" },
			{ "PULSE_CHANNEL_UP", "TPANUP" }, { "PULSE_CHANNEL_DOWN", "TPANDOWN" },
			{ "PRESET_UP", "TPANUP" }, { "PRESET_DOWN", "TPANDOWN" },
		}
		for _, row in ipairs(walks) do
			it(row[1] .. " sends " .. row[2], function()
				connect()
				assert.are.equal("sent", cmd(row[1]))
				advance(500)
				assert.are.same({ row[2] }, writes())
			end)
		end

		it("SET_PRESET sends the preset plus one", function()
			connect()
			assert.are.equal("sent", cmd("SET_PRESET", { PRESET = 0 }))
			advance(500)
			assert.are.same({ "TPAN01" }, writes())
			assert.are.equal(1, session:state():get("tuner.preset"))
			reset()
			assert.are.equal("sent", cmd("SET_PRESET", { PresetNum = "6" }))
			advance(500)
			assert.are.same({ "TPAN07" }, writes())
			assert.are.equal(7, session:state():get("tuner.preset"))
			reset()
			assert.are.equal("sent", cmd("SET_PRESET", { PRESET = 55 }))
			advance(500)
			assert.are.same({ "TPAN56" }, writes())
		end)

		it("SET_PRESET refuses outside 1-56 after the shift", function()
			connect()
			assert.are.equal("refused", cmd("SET_PRESET", { PRESET = 56 }))
			assert.are.equal("refused", cmd("SET_PRESET", { PRESET = -1 }))
			assert.are.equal("refused", cmd("SET_PRESET", {}))
			advance(500)
			assert.are.same({}, writes())
		end)

		it("a stored preset recalls its frequency", function()
			connect({ tuner_presets = { [3] = "009150" } })
			cmd("SET_PRESET", { PRESET = 2 })
			advance(500)
			assert.are.same({ "TPAN03" }, writes())
			assert.is_true(tuned("FM", 9150))
		end)
	end)

	-- #51 (PF7)
	describe("channel keys, toggle and media info", function()
		local keys = {
			{ "START_CH_UP", "TPANUP" }, { "START_CH_DOWN", "TPANDOWN" },
			{ "SKIP_FWD", "TFANUP" }, { "SKIP_REV", "TFANDOWN" },
		}
		for _, row in ipairs(keys) do
			it(row[1] .. " sends " .. row[2], function()
				connect()
				assert.are.equal("sent", cmd(row[1]))
				advance(500)
				assert.are.same({ row[2] }, writes())
			end)
		end

		it("a STOP_CH key sends nothing after a START_CH", function()
			connect()
			cmd("START_CH_UP")
			cmd("STOP_CH_UP")
			advance(500)
			assert.are.same({ "TPANUP" }, writes())
		end)

		it("INPUT_TOGGLE flips FM to AM and back", function()
			connect()
			assert.are.equal("FM", session:state():get("tuner.band"))
			assert.are.equal("sent", cmd("INPUT_TOGGLE"))
			advance(2500)
			assert.are.same({ "TMANAM" }, writes())
			assert.are.equal("AM", session:state():get("tuner.band"))
			reset()
			assert.are.equal("sent", cmd("INPUT_TOGGLE"))
			advance(2500)
			assert.are.same({ "TMANFM" }, writes())
			assert.are.equal("FM", session:state():get("tuner.band"))
		end)

		it("INPUT_TOGGLE is refused while the band is unknown", function()
			connect()
			local sent = {}
			tuner.session = {
				link_state = function() return "connected" end,
				state = function() return { get = function() end } end,
				send = function(_, c) sent[#sent + 1] = c end,
				set = function(_, c) sent[#sent + 1] = c end,
			}
			assert.are.equal("refused", cmd("INPUT_TOGGLE"))
			assert.are.same({}, sent)
		end)

		it("REQUEST_CURRENT_MEDIA_INFO reads the band and the frequency", function()
			connect()
			assert.are.equal("sent", cmd("REQUEST_CURRENT_MEDIA_INFO"))
			advance(500)
			local asked = {}
			for i = mark + 1, #rcv:log() do
				local e = rcv:log()[i]
				if e.dir == "rx" then
					asked[#asked + 1] = e.line
				end
			end
			assert.are.same({ "TMAN?", "TFAN?" }, asked)
		end)

		it("REQUEST_CURRENT_MEDIA_INFO sends nothing while offline", function()
			setup()
			assert.are.equal("offline", cmd("REQUEST_CURRENT_MEDIA_INFO"))
		end)
	end)

	-- #51 (PF5): the queue holds after a band select
	describe("pause after a band select", function()
		local function sent_at(line)
			for i = mark + 1, #rcv:log() do
				local e = rcv:log()[i]
				if e.dir == "rx" and e.line == line then
					return e.at
				end
			end
		end

		it("holds 1250 ms after AM before the frequency", function()
			connect()
			cmd("SET_CHANNEL", { CHANNEL = "1010", BANDTYPE = "AM" })
			advance(3000)
			local band, freq = sent_at("TMANAM"), sent_at("TFAN101000")
			assert.is_truthy(band and freq)
			assert.is_true(freq - band >= 1250, "gap " .. (freq - band))
		end)

		it("holds 2000 ms after FM before the frequency", function()
			connect()
			cmd("SET_INPUT", { INPUT = 3020 })
			advance(3000)
			reset()
			cmd("SET_CHANNEL", { CHANNEL = "99.5" })
			advance(4000)
			local band, freq = sent_at("TMANFM"), sent_at("TFAN009950")
			assert.is_truthy(band and freq)
			assert.is_true(freq - band >= 2000, "gap " .. (freq - band))
		end)

		it("holds the next command after SET_INPUT and INPUT_TOGGLE too", function()
			connect()
			cmd("INPUT_TOGGLE")
			cmd("TUNE_UP")
			advance(3000)
			assert.is_true(sent_at("TFANUP") - sent_at("TMANAM") >= 1250)
		end)

		it("marks the band command with its pause", function()
			connect()
			local metas = {}
			local real = session.send
			session.send = function(self, c, meta)
				metas[c] = meta
				return real(self, c, meta)
			end
			cmd("SET_CHANNEL", { CHANNEL = "1010", BANDTYPE = "AM" })
			cmd("SET_INPUT", { INPUT = 3021 })
			assert.are.equal(1250, metas.TMANAM.pause_ms)
			assert.are.equal(2000, require("dn.tuner").BAND_PAUSE_MS.FM)
		end)
	end)

	-- #51 (PF6): the proxy's ON and OFF follow the receiver's reports
	describe("tuner proxy ON and OFF", function()
		local function onoff()
			local out = {}
			for _, n in ipairs(notes) do
				if n.command == "ON" or n.command == "OFF" then
					out[#out + 1] = n.command
				end
			end
			return out
		end

		it("ON when the input becomes the tuner while the zone is on", function()
			connect()
			rcv:front_panel("SITUNER")
			advance(500)
			assert.are.same({ "ON" }, onoff())
			assert.are.equal(5002, notes[1].binding)
			assert.are.equal("ON", notes[1].command)
			assert.are.equal("INPUT_CHANGED", notes[2].command) -- then the channel, from state
		end)

		it("OFF when the input leaves the tuner", function()
			connect()
			rcv:front_panel("SITUNER")
			advance(500)
			rcv:front_panel("SIDVD")
			advance(500)
			assert.are.same({ "ON", "OFF" }, onoff())
		end)

		it("OFF when the main zone goes off, ON again when it returns", function()
			connect()
			rcv:front_panel("SITUNER")
			advance(500)
			rcv:front_panel("ZMOFF")
			advance(500)
			assert.are.same({ "ON", "OFF" }, onoff())
			rcv:front_panel("ZMON")
			advance(500)
			assert.are.same({ "ON", "OFF", "ON" }, onoff())
		end)

		it("FU7: OFF when the unit goes to standby, whatever the stale main.power says, ON again on wake", function()
			connect()
			rcv:front_panel("SITUNER")
			advance(500)
			rcv:emit("PWSTANDBY")
			advance(500)
			assert.are.equal("on", session:state():get("main.power")) -- a unit in standby does not report ZM
			assert.are.same({ "ON", "OFF" }, onoff())
			rcv:emit("PWON")
			advance(500)
			assert.are.same({ "ON", "OFF", "ON" }, onoff())
		end)

		it("FU7: no ON from the connect read of a unit in standby with a stale main.power", function()
			connect()
			rcv:front_panel("SITUNER")
			advance(500)
			rcv:emit("PWSTANDBY")
			advance(500)
			reset()
			tuner.active = false
			tuner:on_probe_done()
			assert.are.same({}, onoff())
		end)

		it("nothing while the zone is off, and a repeat is not a change", function()
			connect()
			rcv:front_panel("ZMOFF")
			advance(500)
			rcv:front_panel("SITUNER")
			advance(500)
			assert.are.same({}, onoff())
			rcv:front_panel("SITUNER")
			advance(500)
			assert.are.same({}, onoff())
		end)

		it("sending a command alone does not turn it ON", function()
			connect()
			rcv:go_silent(true)
			cmd("SET_CHANNEL", { CHANNEL = "99.5" })
			advance(3000)
			assert.are.same({}, onoff())
		end)

		it("on_probe_done sends ON once when the tuner is already the input", function()
			connect()
			rcv:front_panel("SITUNER")
			advance(500)
			notes = {}
			tuner:on_probe_done()
			assert.are.same({}, onoff())
			assert.are.equal("INPUT_CHANGED", notes[1].command)
		end)

		it("on_probe_done sends the ON with the channel set when first told", function()
			setup({}, function(r)
				r.state.main.input = "TUNER"
			end)
			advance(CONNECT_MS + 1000)
			assert.are.same({ "ON" }, onoff())
			assert.are.equal("ON", notes[1].command)
			assert.are.equal("INPUT_CHANGED", notes[2].command)
			assert.are.equal(3, #notes)
		end)

		it("stop() ends them", function()
			connect()
			tuner:stop()
			rcv:front_panel("SITUNER")
			advance(500)
			assert.are.same({}, notes)
		end)
	end)

	describe("SET_INPUT", function()
		it("3020 selects AM and 3021 selects FM", function()
			connect()
			assert.are.equal("sent", cmd("SET_INPUT", { INPUT = 3020 }))
			advance(500)
			assert.are.same({ "TMANAM" }, writes())
			assert.are.equal("AM", session:state():get("tuner.band"))
			reset()
			assert.are.equal("sent", cmd("SET_INPUT", { INPUT = 3021 }))
			advance(2500)
			assert.are.same({ "TMANFM" }, writes())
			assert.are.equal("FM", session:state():get("tuner.band"))
		end)

		it("another id is ignored", function()
			connect()
			assert.are.equal("ignored", cmd("SET_INPUT", { INPUT = 3011 }))
			advance(500)
			assert.are.same({}, writes())
		end)
	end)

	describe("commands that send nothing", function()
		local names = {
			"STOP_CH_UP", "STOP_CH_DOWN", "START_SEARCH_UP", "STOP_SEARCH_DOWN",
			"SEARCH_UP", "SEARCH_DOWN", "SCAN_UP", "NUMBER5", "ON", "OFF", "RECALL", "START_PAGE_UP",
		}
		for _, name in ipairs(names) do
			it(name .. " is ignored", function()
				connect()
				assert.are.equal("ignored", cmd(name))
				advance(500)
				assert.are.same({}, writes())
			end)
		end

		it("an unknown command is nil", function()
			connect()
			assert.is_nil(cmd("FROBNICATE"))
		end)

		it("never selects the receiver's input", function()
			connect()
			cmd("SET_CHANNEL", { CHANNEL = "99.5" })
			cmd("SET_CHANNEL", { CHANNEL = "1010" })
			advance(3000)
			for _, line in ipairs(writes()) do
				assert.is_nil(line:match("^SI"))
			end
			assert.are.equal("SAT/CBL", session:state():get("main.input"))
		end)
	end)

	-- -----------------------------------------------------------------
	-- notifications (D3: from state only)

	describe("notifications", function()
		it("sends nothing for the command, only for the receiver's answer", function()
			connect()
			rcv:go_silent(true)
			cmd("SET_CHANNEL", { CHANNEL = "99.5" })
			advance(1500)
			assert.are.same({}, notes)
		end)

		it("INPUT_CHANGED then CHANNEL_CHANGED for an FM change", function()
			connect()
			cmd("SET_CHANNEL", { CHANNEL = "105.7" })
			advance(1500)
			assert.are.equal(2, #notes)
			assert.are.equal("INPUT_CHANGED", notes[1].command)
			assert.are.equal(5002, notes[1].binding)
			assert.are.same({ INPUT = 3021, BANDTYPE = "FMBand", MINCHANNEL = 8750, MAXCHANNEL = 10790,
				CHANNELSPACING = 20 }, notes[1].params)
			assert.are.equal("CHANNEL_CHANGED", notes[2].command)
			assert.are.equal(5002, notes[2].binding)
			assert.are.same({ CHANNEL = 10570 }, notes[2].params)
		end)

		it("an AM change goes out on 3020 in kHz, once the frequency has arrived", function()
			connect()
			cmd("SET_CHANNEL", { CHANNEL = "1010", BANDTYPE = "AM" })
			advance(3000)
			-- the band report alone (with the old FM frequency) sends nothing; the frequencies do
			local inputs, chans = {}, {}
			for _, n in ipairs(notes) do
				if n.command == "INPUT_CHANGED" then
					inputs[#inputs + 1] = n.params
				else
					chans[#chans + 1] = n.params.CHANNEL
				end
			end
			assert.are.same({ 530, 1010 }, chans)
			for _, p in ipairs(inputs) do
				assert.are.same({ INPUT = 3020, BANDTYPE = "AMBand", MINCHANNEL = 520, MAXCHANNEL = 1710,
					CHANNELSPACING = 10 }, p)
			end
			assert.are.equal("INPUT_CHANGED", notes[#notes - 1].command)
			assert.are.equal("CHANNEL_CHANGED", notes[#notes].command)
		end)

		it("follows a change made at the front panel", function()
			connect()
			rcv:front_panel("TFAN009810")
			advance(500)
			assert.are.equal(2, #notes)
			assert.are.same({ CHANNEL = 9810 }, notes[2].params)
		end)

		it("a repeated frequency is not a change", function()
			connect()
			rcv:front_panel("TFAN009810")
			advance(500)
			notes = {}
			rcv:front_panel("TFAN009810")
			advance(500)
			assert.are.same({}, notes)
		end)

		it("a preset recall notifies its frequency; the preset itself has no notification", function()
			connect({ tuner_presets = { [3] = "009150" } })
			cmd("SET_PRESET", { PRESET = 2 })
			advance(1500)
			assert.are.equal(2, #notes)
			assert.are.same({ CHANNEL = 9150 }, notes[2].params)
			notes = {}
			cmd("SET_PRESET", { PRESET = 4 })
			advance(1500)
			assert.are.same({}, notes)
		end)

		it("on_probe_done sends the whole set once from the state", function()
			connect()
			tuner:on_probe_done()
			assert.are.equal(2, #notes)
			assert.are.equal("INPUT_CHANGED", notes[1].command)
			assert.are.same({ CHANNEL = 8750 }, notes[2].params)
		end)

		it("on_probe_done sends nothing while the frequency is unknown", function()
			setup()
			tuner:on_probe_done()
			assert.are.same({}, notes)
		end)

		it("stop() ends notifications and commands", function()
			connect()
			tuner:stop()
			assert.are.equal("stopped", cmd("TUNE_UP"))
			rcv:front_panel("TFAN009810")
			advance(500)
			assert.are.same({}, notes)
		end)
	end)

	describe("offline (stage 3 review M2)", function()
		it("sends nothing while not connected, and nothing at the next connect", function()
			setup()
			assert.are_not.equal("connected", session:link_state())
			assert.are.equal("offline", cmd("SET_CHANNEL", { CHANNEL = "105.7" }))
			assert.are.equal("offline", cmd("PRESET_UP"))
			assert.is_nil(cmd("NOT_A_TUNER_COMMAND"))
			advance(CONNECT_MS + 5000)
			assert.are.equal("connected", session:link_state())
			for _, e in ipairs(rcv:log()) do
				assert.is_nil(e.dir == "rx" and e.line:match("^TFAN0") or nil, "sent after the connect")
				assert.are_not.equal("TPANUP", e.dir == "rx" and e.line or nil)
			end
		end)
	end)

	describe("resolve_channel", function()
		local t
		before_each(function()
			package.loaded["dn.tuner"] = nil
			t = require("dn.tuner")
		end)

		local rows = {
			{ "105.7", nil, "FM", 10570 },
			{ "87.5", nil, "FM", 8750 },
			{ "107.9", nil, "FM", 10790 },
			{ "10570", nil, "FM", 10570 },
			{ "520", nil, "AM", 520 },
			{ "520", "AMBand", "AM", 520 },
			{ "1710", nil, "AM", 1710 },
			{ "1010", "AMBand", "AM", 1010 },
			{ "97", "FM", "FM", 9700 },
			{ "1010.0", "AM", "AM", 1010 },
		}
		for _, row in ipairs(rows) do
			it("reads " .. row[1] .. " with " .. tostring(row[2]), function()
				local band, value = t.resolve_channel(row[1], row[2])
				assert.are.equal(row[3], band)
				assert.are.equal(row[4], value)
			end)
		end

		it("refuses what is out of range", function()
			assert.is_nil(t.resolve_channel("86.9"))
			assert.is_nil(t.resolve_channel("108.1"))
			assert.is_nil(t.resolve_channel("519"))
			assert.is_nil(t.resolve_channel("1711", "AM"))
			assert.is_nil(t.resolve_channel(nil))
		end)
	end)
end)
