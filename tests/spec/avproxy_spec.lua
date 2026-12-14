-- RealAVR: end-to-end specs of the receiver proxy through dn.session, the fake runtime and the fake receiver.
-- Copyright 2026 Cory Fair. Apache-2.0.
--
-- Contract: docs/stage2-design.md section 4 (every row of 4.1, 4.2 and 4.3). All time is the virtual clock.

local fake_c4 = require("helpers.fake_c4")
local fake_receiver = require("helpers.fake_receiver")

local MODULES = {
	"dn.log", "dn.runtime", "dn.session", "dn.link", "dn.queue", "dn.parser", "dn.state",
	"dn.volume", "dn.inputs", "dn.avproxy",
}

local CONNECT_MS = 25000 -- the connect read (and the reread a receiver that is on causes) is over

describe("dn.avproxy", function()
	local fake, rcv, session, proxy, props, notes, refused, mark, timers

	-- Boot the session and the proxy against a fake receiver. `prep(rcv)` runs before the link starts
	-- (front-panel changes made while nobody listens set the receiver's starting state).
	local function setup(rcv_opts, prop_over, prep)
		for _, m in ipairs(MODULES) do
			package.loaded[m] = nil
		end
		fake = fake_c4.install({})
		rcv = fake_receiver.new(fake.clock, rcv_opts or {})
		fake:attach_receiver(rcv)
		if prep then
			prep(rcv)
		end
		props = { max_db = 0, enforce_max = true, step_main = 1, step_z2 = 1, standby_all_off = false }
		for k, v in pairs(prop_over or {}) do
			props[k] = v
		end
		notes, refused, timers = {}, {}, {}
		local deps = fake.deps()
		-- the proxy's own deps record every timer it arms, so stop() can be checked
		local proxy_deps = {
			now = deps.now,
			log = deps.log,
			after = function(ms, fn)
				local rec = { ms = ms }
				rec.handle = deps.after(ms, function()
					rec.fired = true
					fn()
				end)
				timers[#timers + 1] = rec
				return rec.handle
			end,
		}
		local hooks = {}
		local runtime = require("dn.runtime")
		session = require("dn.session").new(deps, runtime.net(), hooks)
		proxy = require("dn.avproxy").new(proxy_deps, session, function(binding, command, params)
			notes[#notes + 1] = { binding = binding, command = command, params = params, at = fake.clock:now() }
		end, function()
			return props
		end)
		hooks.on_change = function(path, value)
			proxy:on_change(path, value)
		end
		hooks.on_connection = function(_, st)
			proxy:on_connection(st)
		end
		hooks.on_probe_done = function()
			proxy:on_probe_done()
		end
		hooks.on_refused = function(name)
			refused[#refused + 1] = name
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

	-- From here on, writes and notifications are counted afresh.
	local function reset()
		notes = {}
		refused = {}
		mark = #rcv:log()
	end

	local function connect(rcv_opts, prop_over, prep)
		setup(rcv_opts, prop_over, prep)
		advance(CONNECT_MS)
		assert.are.equal("connected", session:link_state())
		reset()
	end

	-- The commands the receiver received since the mark, queries left out.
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

	local function write_entries()
		local out = {}
		for i = mark + 1, #rcv:log() do
			local e = rcv:log()[i]
			if e.dir == "rx" and not e.line:match("%?$") then
				out[#out + 1] = e
			end
		end
		return out
	end

	local function count(list, value)
		local n = 0
		for _, v in ipairs(list) do
			if v == value then
				n = n + 1
			end
		end
		return n
	end

	local function cmd(name, params)
		return proxy:command(5001, name, params or {})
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

	local function last_note(command)
		local list = named(command)
		return list[#list]
	end

	local function logged(level, pattern)
		for _, l in ipairs(fake.logs) do
			if l.level == level and l.msg:find(pattern) then
				return true
			end
		end
		return false
	end

	local function zone2_on()
		rcv:front_panel("Z2ON")
		advance(500)
		reset()
	end

	after_each(function()
		if proxy then
			proxy:stop()
		end
		if session then
			session:stop()
		end
		rawset(_G, "ReceivedFromNetwork", nil)
		rawset(_G, "OnConnectionStatusChanged", nil)
		fake_c4.uninstall(fake)
		proxy, session = nil, nil
	end)

	-- -----------------------------------------------------------------
	-- 4.1 power

	describe("power (4.1, D13, D22, D24)", function()
		it("logs ON and OFF and ignores them (D24)", function()
			connect()
			assert.are.equal("ignored", cmd("ON"))
			assert.are.equal("ignored", cmd("OFF"))
			advance(2000)
			assert.are.same({}, writes())
			assert.are.same({}, notes)
			assert.is_true(logged("info", "D24"))
		end)

		local connect_rows = {
			{ name = "main, zone off", output = 4000, prep = "ZMOFF", wire = "ZMON", path = "main.power" },
			{ name = "zone 2, zone off", output = 4001, wire = "Z2ON", path = "zone2.power" },
			{ name = "main, already on", output = 4000, wire = nil, path = "main.power" },
			{ name = "zone 2, already on", output = 4001, prep = "Z2ON", wire = nil, path = "zone2.power" },
			{ name = "no OUTPUT means main", output = nil, prep = "ZMOFF", wire = "ZMON", path = "main.power" },
		}
		for _, row in ipairs(connect_rows) do
			it("CONNECT_OUTPUT: " .. row.name, function()
				connect()
				if row.prep then
					rcv:front_panel(row.prep)
					advance(500)
					reset()
				end
				cmd("CONNECT_OUTPUT", { OUTPUT = row.output })
				advance(3000)
				assert.are.same(row.wire and { row.wire } or {}, writes())
				assert.are.equal("on", session:state():get(row.path))
				assert.are.same({}, refused)
			end)
		end

		it("CONNECT_OUTPUT from standby waits for the boot before the room's input and level", function()
			connect({ power = "standby", boot_ms = 1500 })
			assert.are.equal("off", session:state():get("main.power"))
			local t0 = fake.clock:now()
			assert.are.equal("sent", cmd("CONNECT_OUTPUT", { OUTPUT = 4000 }))
			assert.are.equal("held", cmd("SET_INPUT", { INPUT = 1003, OUTPUT = 2000 }))
			assert.are.equal("held", cmd("SET_VOLUME_LEVEL", { LEVEL = 25, OUTPUT = 4000 }))
			assert.are.equal("held", cmd("MUTE_OFF", { OUTPUT = 4000 }))
			advance(1400)
			assert.are.same({ "ZMON" }, writes()) -- nothing more while the receiver boots
			advance(9000)
			local w = write_entries()
			assert.are.same({ "ZMON", "SIBD", "MV25", "MUOFF" }, writes())
			for i = 2, #w do
				assert.is_true(w[i].at >= t0 + 1500, w[i].line .. " sent during the boot")
			end
			assert.is_nil(w[2].ignored)
			assert.are.equal("BD", rcv.state.main.input)
			assert.are.equal(25, rcv.state.main.volume)
			assert.are.same({}, refused)
			assert.are.same({ {} }, named("ON"))
			assert.are.same({ { INPUT = 3003, OUTPUT = 4000 }, { INPUT = 1003, OUTPUT = 2000 } },
				named("INPUT_OUTPUT_CHANGED"))
			assert.are.same({ LEVEL = 25, OUTPUT = 4000 }, last_note("VOLUME_LEVEL_CHANGED"))
		end)

		it("#47: a held input waits out the receiver's settle after a power-on from standby", function()
			-- hardware 2026-12-13: ZMON echoed after 0.5 s, SIMPLAY sent 1.0 s after ZMON was lost
			connect({ power = "standby", boot_ms = 500, settle_ms = 3000 })
			cmd("CONNECT_OUTPUT", { OUTPUT = 4000 })
			cmd("SET_INPUT", { INPUT = 1005, OUTPUT = 2000 })
			advance(3900)
			assert.are.same({ "ZMON" }, writes()) -- nothing while the receiver wakes
			advance(3000)
			assert.are.same({ "ZMON", "SIMPLAY" }, writes())
			assert.are.equal("MPLAY", rcv.state.main.input)
			assert.are.same({}, refused)
		end)

		it("drops held sets when the zone never comes on", function()
			connect({ power = "standby", network_control = true })
			rcv:go_silent(true)
			cmd("SET_INPUT", { INPUT = 3009, OUTPUT = 4000 })
			advance(16000)
			rcv:resume()
			rcv:front_panel("ZMON")
			advance(3000)
			assert.are.same({}, writes())
			assert.is_true(logged("info", "dropped held"))
		end)

		it("D13: sends our ON once more when the zone reports off within 15 s, exactly once", function()
			connect()
			cmd("CONNECT_OUTPUT", { OUTPUT = 4001 })
			advance(2000)
			rcv:front_panel("Z2OFF")
			advance(4500) -- the power pause after Z2ON (#47)
			assert.are.same({ "Z2ON", "Z2ON" }, writes())
			assert.are.equal("on", session:state():get("zone2.power"))
			rcv:front_panel("Z2OFF")
			advance(3000)
			assert.are.same({ "Z2ON", "Z2ON" }, writes())
			assert.are.equal("off", session:state():get("zone2.power"))
		end)

		it("D13: no retry after 15 s, and none for a zone we did not turn on", function()
			connect()
			cmd("CONNECT_OUTPUT", { OUTPUT = 4001 })
			advance(15500)
			rcv:front_panel("Z2OFF")
			rcv:front_panel("ZMOFF")
			advance(3000)
			assert.are.same({ "Z2ON" }, writes())
		end)

		it("D13: no retry after our own DISCONNECT_OUTPUT", function()
			connect()
			cmd("CONNECT_OUTPUT", { OUTPUT = 4001 })
			advance(1500)
			cmd("DISCONNECT_OUTPUT", { OUTPUT = 4001 })
			advance(3000)
			assert.are.same({ "Z2ON", "Z2OFF" }, writes())
		end)

		local off_rows = {
			{ name = "main, standby off", output = 4000, standby = false, wire = { "ZMOFF" } },
			{ name = "main, other zone off (D22)", output = 4000, standby = true, wire = { "ZMOFF", "PWSTANDBY" } },
			{ name = "main, other zone on (K17)", output = 4000, standby = true, z2 = true, wire = { "ZMOFF" } },
			{ name = "zone 2, main off (D22)", output = 4001, standby = true, z2 = true, main_off = true,
				wire = { "Z2OFF", "PWSTANDBY" } },
			{ name = "zone 2, main on (K17)", output = 4001, standby = true, z2 = true, wire = { "Z2OFF" } },
			{ name = "main, other zone unknown: no standby (K17, avrsim R8)", output = 4000, standby = true,
				no_z2 = true, wire = { "ZMOFF" } },
		}
		for _, row in ipairs(off_rows) do
			it("DISCONNECT_OUTPUT: " .. row.name, function()
				connect({ zone2_available = not row.no_z2 }, { standby_all_off = row.standby })
				if row.z2 then
					rcv:front_panel("Z2ON")
				end
				if row.main_off then
					rcv:front_panel("ZMOFF")
				end
				advance(500)
				reset()
				cmd("DISCONNECT_OUTPUT", { OUTPUT = row.output })
				advance(3000)
				assert.are.same(row.wire, writes())
				assert.are.same({}, refused)
			end)
		end

		it("D22: no standby while our own ON for the other zone is unanswered", function()
			connect({}, { standby_all_off = true })
			rcv:go_silent(true)
			cmd("CONNECT_OUTPUT", { OUTPUT = 4001 })
			cmd("DISCONNECT_OUTPUT", { OUTPUT = 4000 })
			rcv:resume()
			advance(3000)
			assert.are.equal(0, count(writes(), "PWSTANDBY"))
		end)

		it("CONNECT_OUTPUT right after DISCONNECT_OUTPUT turns the zone back on", function()
			connect()
			cmd("DISCONNECT_OUTPUT", { OUTPUT = 4000 })
			cmd("CONNECT_OUTPUT", { OUTPUT = 4000 })
			advance(4000)
			assert.are.equal("on", session:state():get("main.power"))
			assert.are.equal("on", rcv.state.main.power)
		end)
	end)

	-- -----------------------------------------------------------------
	-- 4.1 volume

	describe("volume (4.1, D4)", function()
		local level_rows = { -- the stock driver's scale: level N is MV N, 80 = 0 dB (#18)
			{ z = 0, level = 60, wire = "MV60" },
			{ z = 0, level = 33, wire = "MV33" },
			{ z = 0, level = 100, wire = "MV80", back = 80 }, -- capped at the default Max Volume 0 dB
			{ z = 0, level = 0, wire = "MV00" },
			{ z = 0, level = 100, max_db = -10, wire = "MV70", back = 70 },
			{ z = 0, level = 100, max_db = 18, mvmax = 60, wire = "MV60", back = 60 },
			{ z = 0, level = 50, max_db = 18, mvmax = 60, wire = "MV50" },
			{ z = 0, level = 98, max_db = 18, wire = "MV98", back = 100 },
			{ z = 1, level = 60, wire = "Z260" },
			{ z = 1, level = 33, wire = "Z233" },
			{ z = 1, level = 100, max_db = 18, mvmax = 60, wire = "Z298" }, -- MVMAX limits main only (R21)
		}
		for _, row in ipairs(level_rows) do
			it(string.format("SET_VOLUME_LEVEL %d on zone %d (max %s dB, MVMAX %s) -> %s and back",
				row.level, row.z, tostring(row.max_db or 0), tostring(row.mvmax or 98), row.wire), function()
				connect({ max_volume = row.mvmax }, { max_db = row.max_db or 0 })
				if row.z == 1 then
					zone2_on()
				end
				cmd("SET_VOLUME_LEVEL", { LEVEL = row.level, OUTPUT = 4000 + row.z })
				advance(2000)
				assert.are.same({ row.wire }, writes())
				assert.are.same({ LEVEL = row.back or row.level, OUTPUT = 4000 + row.z }, last_note("VOLUME_LEVEL_CHANGED"))
				assert.are.same({}, refused)
			end)
		end

		local feedback_rows = {
			{ panel = "MV455", note = { LEVEL = 45, OUTPUT = 4000 } },
			{ panel = "MV80", note = { LEVEL = 80, OUTPUT = 4000 } },
			{ panel = "Z2455", z2 = true, note = { LEVEL = 45, OUTPUT = 4001 } },
			{ panel = "Z200", z2 = true, note = { LEVEL = 0, OUTPUT = 4001 } },
		}
		for _, row in ipairs(feedback_rows) do
			it("reports the receiver's " .. row.panel .. " as a level", function()
				connect()
				if row.z2 then
					zone2_on()
				end
				rcv:front_panel(row.panel)
				advance(500)
				assert.are.same({ row.note }, named("VOLUME_LEVEL_CHANGED"))
				assert.are.same({}, writes())
			end)
		end

		it("set_half (stage 3): sends a half-dB level, bounded by the cap", function()
			connect()
			assert.are.equal("sent", proxy:set_half(0, 91))
			advance(1000)
			assert.are.same({ "MV455" }, writes())
			reset()
			assert.are.equal("sent", proxy:set_half(0, 190))
			advance(1000)
			assert.are.same({ "MV80" }, writes())
		end)

		it("set_half refuses a zone that is not on, and a bad zone", function()
			connect()
			assert.are.equal("off", proxy:set_half(1, 60))
			assert.are.equal("refused", proxy:set_half(2, 60))
			advance(1000)
			assert.are.same({}, writes())
		end)

		it("accepts Director's parameter names in any case", function()
			connect()
			cmd("SET_VOLUME_LEVEL", { Level = "25", Output = "4000" })
			advance(1000)
			assert.are.same({ "MV25" }, writes())
		end)

		local pulse_rows = {
			{ name = "main up by 1 dB", z = 0, cmd = "PULSE_VOL_UP", n = 3, step = 1, final = 43 },
			{ name = "main down by 0.5 dB", z = 0, cmd = "PULSE_VOL_DOWN", n = 3, step = 0.5, final = 38.5 },
			{ name = "main up by 2 dB", z = 0, cmd = "PULSE_VOL_UP", n = 2, step = 2, final = 44 },
			{ name = "zone 2 up by 1 dB", z = 1, cmd = "PULSE_VOL_UP", n = 3, step = 1, final = 43 },
			{ name = "zone 2 down by 2 dB", z = 1, cmd = "PULSE_VOL_DOWN", n = 2, step = 2, final = 36 },
		}
		for _, row in ipairs(pulse_rows) do
			it("steps pulses from the target while sets are pending: " .. row.name, function()
				connect({}, { step_main = row.step, step_z2 = row.step })
				if row.z == 1 then
					zone2_on()
				end
				for _ = 1, row.n do
					cmd(row.cmd, { OUTPUT = 4000 + row.z })
				end
				advance(2000)
				local path = row.z == 0 and "main.volume" or "zone2.volume"
				assert.are.equal(row.final, session:state():get(path))
				assert.are.equal(row.final, row.z == 0 and rcv.state.main.volume or rcv.state.zone2.volume)
				assert.are.same({}, refused)
			end)
		end

		it("steps from the state again once the echo is in", function()
			connect()
			cmd("PULSE_VOL_UP", { OUTPUT = 4000 })
			advance(1000)
			rcv:front_panel("MV30")
			advance(500)
			cmd("PULSE_VOL_UP", { OUTPUT = 4000 })
			advance(1000)
			assert.are.same({ "MV41", "MV31" }, writes())
		end)

		it("sends nothing for a pulse at the cap or at 0", function()
			connect({}, { max_db = -40 })
			assert.are.equal("at the limit", cmd("PULSE_VOL_UP", { OUTPUT = 4000 })) -- 40 is the cap
			rcv:front_panel("MV00")
			advance(500)
			reset()
			assert.are.equal("at the limit", cmd("PULSE_VOL_DOWN", { OUTPUT = 4000 }))
			advance(1000)
			assert.are.same({}, writes())
		end)

		it("ramps every 250 ms and stops at the cap", function()
			connect({ volume = 76 }, { max_db = -2 }) -- above MV 70 a tick is the plain step
			cmd("START_VOL_UP", { OUTPUT = 4000 })
			advance(3000)
			local w = write_entries()
			assert.are.same({ "MV77", "MV78" }, writes())
			assert.are.equal(250, w[2].at - w[1].at)
			assert.is_nil(proxy.ramps[0])
		end)

		it("ramps down and stops at 0", function()
			connect({ volume = 1 }, { step_main = 0.5 })
			cmd("START_VOL_DOWN", { OUTPUT = 4000 })
			advance(3000)
			assert.are.same({ "MV00" }, writes()) -- x4 at low volume: 2 dB from MV 1 is 0
			assert.is_nil(proxy.ramps[0])
		end)

		-- PF8 (#52): low-volume ramp acceleration; our own constants, the stock driver's behaviour.
		local accel_rows = {
			-- start MV, step dB, expected first tick
			{ from = 30, step = 0.5, want = "MV32" }, -- up to MV 40: x4 for a 0.5 dB step
			{ from = 30, step = 1, want = "MV33" }, -- x3 for 1 dB
			{ from = 30, step = 2, want = "MV36" }, -- and for 2 dB
			{ from = 40, step = 1, want = "MV43" }, -- 40 is still in the first band
			{ from = 50, step = 1, want = "MV52" }, -- up to MV 70: x2
			{ from = 50, step = 0.5, want = "MV51" },
			{ from = 70, step = 1, want = "MV72" },
			{ from = 71, step = 1, want = "MV72" }, -- above 70: the plain step
			{ from = 75, step = 0.5, want = "MV755" },
			{ from = 75, step = 2, want = "MV77" },
		}
		for _, row in ipairs(accel_rows) do
			it(("accelerates a ramp from MV %d with a %s dB step: %s"):format(row.from, row.step, row.want), function()
				connect({ volume = row.from }, { step_main = row.step })
				cmd("START_VOL_UP", { OUTPUT = 4000 })
				advance(300)
				cmd("STOP_VOL_UP", { OUTPUT = 4000 })
				assert.are.equal(row.want, writes()[1])
			end)
		end

		it("accelerates a ramp down the same way", function()
			connect({ volume = 30 }, { step_main = 0.5 })
			cmd("START_VOL_DOWN", { OUTPUT = 4000 })
			advance(300)
			cmd("STOP_VOL_DOWN", { OUTPUT = 4000 })
			assert.are.equal("MV28", writes()[1])
		end)

		it("keeps taps at the plain step at low volume", function()
			connect({ volume = 30 }, { step_main = 0.5 })
			cmd("PULSE_VOL_UP", { OUTPUT = 4000 })
			advance(600)
			assert.are.same({ "MV305" }, writes())
		end)

		it("takes the ramp rate from the property, read at every tick", function()
			connect({ volume = 30 }, { ramp_ms = 400 })
			cmd("START_VOL_UP", { OUTPUT = 4000 })
			local rec = timers[#timers]
			assert.are.equal(400, rec.ms)
			props.ramp_ms = 120
			advance(400)
			assert.are.equal(120, timers[#timers].ms)
			cmd("STOP_VOL_UP", { OUTPUT = 4000 })
		end)

		it("keeps the ramp rate in 50-500 ms and defaults it to 250", function()
			connect({ volume = 30 }, { ramp_ms = 10 })
			cmd("START_VOL_UP", { OUTPUT = 4000 })
			assert.are.equal(50, timers[#timers].ms)
			props.ramp_ms = 9000
			advance(100)
			assert.are.equal(500, timers[#timers].ms)
			props.ramp_ms = nil
			advance(600)
			assert.are.equal(250, timers[#timers].ms)
			cmd("STOP_VOL_UP", { OUTPUT = 4000 })
		end)

		it("takes 0.5 dB for the main step when the property gives none", function()
			connect({ volume = 76 }, { step_main = false })
			props.step_main = nil
			cmd("PULSE_VOL_UP", { OUTPUT = 4000 })
			advance(600)
			assert.are.same({ "MV765" }, writes())
		end)

		it("stops a ramp at STOP_VOL_*", function()
			connect()
			cmd("START_VOL_UP", { OUTPUT = 4000 })
			advance(600)
			cmd("STOP_VOL_UP", { OUTPUT = 4000 })
			advance(3000)
			-- x3 at 40, then x2 up to MV 70; MV47 was pushed at 500 ms and still waited at STOP (FU8)
			assert.are.same({ "MV43", "MV45" }, writes())
		end)

		it("stops a Zone 2 ramp at DISCONNECT_OUTPUT of that zone only", function()
			connect()
			zone2_on()
			cmd("START_VOL_UP", { OUTPUT = 4001 })
			cmd("START_VOL_DOWN", { OUTPUT = 4000 })
			advance(300)
			cmd("DISCONNECT_OUTPUT", { OUTPUT = 4001 })
			advance(400)
			local w = writes()
			local z2 = 0
			for _, line in ipairs(w) do
				if line:match("^Z2%d") then
					z2 = z2 + 1
				end
			end
			assert.is_true(z2 >= 1 and z2 <= 2, "Zone 2 ramp writes " .. z2)
			advance(2000)
			local later = 0
			for _, line in ipairs(writes()) do
				if line:match("^Z2%d") then
					later = later + 1
				end
			end
			assert.are.equal(z2, later, "the Zone 2 ramp stopped")
			local main = 0
			for _, line in ipairs(writes()) do
				if line:match("^MV%d") then
					main = main + 1
				end
			end
			assert.is_true(main >= 2, "the main ramp went on")
			cmd("STOP_VOL_DOWN", { OUTPUT = 4000 })
		end)

		it("replaces a ramp with a second START", function()
			connect()
			cmd("START_VOL_UP", { OUTPUT = 4000 })
			advance(300)
			cmd("START_VOL_DOWN", { OUTPUT = 4000 })
			advance(900) -- the first down tick waits for the up level still queued (FU8)
			cmd("STOP_VOL_DOWN", { OUTPUT = 4000 })
			advance(2000)
			local w = writes()
			local peak = 1
			for i, line in ipairs(w) do
				if line > w[peak] then
					peak = i
				end
			end
			assert.is_true(peak < #w, "the ramp turned around")
			for i = peak + 1, #w do
				assert.is_true(w[i] <= w[i - 1], "a falling ramp after the second START: " .. table.concat(w, ","))
			end
			assert.is_nil(proxy.ramps[0])
		end)

		it("stops a ramp on link loss and sends nothing of it after the reconnect", function()
			connect()
			cmd("START_VOL_UP", { OUTPUT = 4000 })
			advance(300)
			rcv:drop()
			local before = #writes()
			assert.is_true(before >= 1)
			advance(35000)
			assert.are.equal("connected", session:link_state())
			assert.are.equal(before, #writes())
			assert.is_nil(proxy.ramps[0])
		end)

		local mute_rows = {
			{ z = 0, cmd = "MUTE_ON", wire = "MUON", mute = "True" },
			{ z = 0, cmd = "MUTE_OFF", wire = "MUOFF", mute = "False", prep = "MUON" },
			{ z = 1, cmd = "MUTE_ON", wire = "Z2MUON", mute = "True" },
			{ z = 1, cmd = "MUTE_OFF", wire = "Z2MUOFF", mute = "False", prep = "Z2MUON" },
			{ z = 0, cmd = "MUTE_TOGGLE", wire = "MUON", mute = "True" },
			{ z = 0, cmd = "MUTE_TOGGLE", wire = "MUOFF", mute = "False", prep = "MUON" },
			{ z = 1, cmd = "MUTE_TOGGLE", wire = "Z2MUON", mute = "True" },
			{ z = 1, cmd = "MUTE_TOGGLE", wire = "Z2MUOFF", mute = "False", prep = "Z2MUON" },
		}
		for _, row in ipairs(mute_rows) do
			it(row.cmd .. " on zone " .. row.z .. (row.prep and (" after " .. row.prep) or "") .. " -> " .. row.wire,
				function()
					connect()
					if row.z == 1 then
						rcv:front_panel("Z2ON")
					end
					if row.prep then
						rcv:front_panel(row.prep)
					end
					advance(500)
					reset()
					assert.are.equal("sent", cmd(row.cmd, { OUTPUT = 4000 + row.z }))
					advance(1000)
					assert.are.same({ row.wire }, writes())
					assert.are.same({ { MUTE = row.mute, OUTPUT = 4000 + row.z } }, named("MUTE_CHANGED"))
				end)
		end

		it("refuses MUTE_TOGGLE while the mute is unknown", function()
			setup()
			advance(60) -- linked, the connect read has not reached MU? yet
			reset()
			assert.is_nil(session:state():get("main.mute"))
			assert.are.equal("unknown", cmd("MUTE_TOGGLE", { OUTPUT = 4000 }))
			advance(CONNECT_MS)
			assert.are.equal(0, count(writes(), "MUON") + count(writes(), "MUOFF"))
			assert.is_true(logged("info", "MUTE_TOGGLE refused"))
		end)
	end)

	-- -----------------------------------------------------------------
	-- 4.1 inputs

	describe("inputs (4.1, R37, I4)", function()
		local input_rows = {
			{ input = 1003, output = 2000, wire = "SIBD",
				notes = { { INPUT = 3003, OUTPUT = 4000 }, { INPUT = 1003, OUTPUT = 2000 } } },
			{ input = 3003, output = 4000, wire = "SIBD",
				notes = { { INPUT = 3003, OUTPUT = 4000 }, { INPUT = 1003, OUTPUT = 2000 } } },
			{ input = 3010, output = 4000, wire = "SIPHONO", notes = { { INPUT = 3010, OUTPUT = 4000 } } },
			{ input = 3012, output = 4000, wire = "SINET", notes = { { INPUT = 3012, OUTPUT = 4000 } } },
			{ input = 3011, output = nil, wire = "SITUNER", notes = { { INPUT = 3011, OUTPUT = 4000 } } },
			{ input = 1004, output = 4001, wire = "Z2GAME", notes = { { INPUT = 3004, OUTPUT = 4001 } } },
			{ input = 3009, output = 4001, wire = "Z2CD", notes = { { INPUT = 3009, OUTPUT = 4001 } } },
			{ input = 3012, output = 4001, wire = "Z2NET", notes = { { INPUT = 3012, OUTPUT = 4001 } } },
			{ input = 3013, output = 4001, wire = "Z2BT", notes = { { INPUT = 3013, OUTPUT = 4001 } } },
		}
		for _, row in ipairs(input_rows) do
			it(string.format("SET_INPUT %d on output %s -> %s", row.input, tostring(row.output), row.wire), function()
				connect()
				if row.output == 4001 then
					zone2_on()
				end
				assert.are.equal("sent", cmd("SET_INPUT", { INPUT = row.input, OUTPUT = row.output }))
				advance(2000)
				assert.are.same({ row.wire }, writes())
				assert.are.same(row.notes, named("INPUT_OUTPUT_CHANGED"))
				assert.are.same({}, refused)
			end)
		end

		it("logs and ignores an unknown input id", function()
			connect()
			assert.are.equal("unknown input", cmd("SET_INPUT", { INPUT = 3099, OUTPUT = 4000 }))
			advance(1000)
			assert.are.same({}, writes())
		end)

		it("takes Bluetooth echoed as NET with no false refusal (R37)", function()
			-- this receiver does not know BT: it ignores SIBT, and the spec answers NET for it
			connect({ inputs = { "CD", "BD", "SAT/CBL", "NET", "TUNER" } })
			cmd("SET_INPUT", { INPUT = 3013, OUTPUT = 4000 })
			advance(400) -- the first command after idle waits the spacing (PF1)
			assert.are.same({ "SIBT" }, writes())
			rcv:emit("SINET")
			advance(7000)
			assert.are.same({}, refused)
			assert.are.same({ { INPUT = 3013, OUTPUT = 4000 } }, named("INPUT_OUTPUT_CHANGED"))
		end)

		it("still reports a Bluetooth selection that is never echoed (D17)", function()
			connect({ inputs = { "CD", "BD", "SAT/CBL", "NET" } })
			cmd("SET_INPUT", { INPUT = 3013, OUTPUT = 4000 })
			advance(7000)
			assert.are.same({ "Input" }, refused)
		end)

		local net_rows = {
			{ name = "HEOS Music selected", select = 3012, note = { { INPUT = 3012, OUTPUT = 4000 } } },
			{ name = "Bluetooth selected", select = 3013, note = { { INPUT = 3013, OUTPUT = 4000 } } },
			{ name = "another input selected", select = 3009, note = {} },
			{ name = "nothing selected", select = nil, note = {} },
		}
		for _, row in ipairs(net_rows) do
			it("resolves a reported NET by the last selection: " .. row.name, function()
				connect()
				rcv:go_silent(true) -- the selection is not applied; the spec reports NET for the receiver
				if row.select then
					cmd("SET_INPUT", { INPUT = row.select, OUTPUT = 4000 })
				end
				advance(200)
				reset()
				rcv:emit("SINET")
				advance(500)
				assert.are.same(row.note, named("INPUT_OUTPUT_CHANGED"))
			end)
		end

		it("forgets the selection when the input is changed elsewhere (R37)", function()
			connect()
			cmd("SET_INPUT", { INPUT = 3013, OUTPUT = 4000 })
			advance(2000)
			rcv:front_panel("SICD")
			advance(1500)
			reset()
			rcv:front_panel("SINET")
			advance(1500)
			assert.are.same({}, named("INPUT_OUTPUT_CHANGED"))
			assert.are.same({}, writes())
		end)

		it("I4: selects our input once more when the receiver comes up on another within 15 s", function()
			connect({ power = "standby" })
			cmd("CONNECT_OUTPUT", { OUTPUT = 4000 })
			cmd("SET_INPUT", { INPUT = 1003, OUTPUT = 2000 })
			advance(5000)
			rcv:front_panel("SINET") -- the HEOS module wakes into its own input
			advance(3000)
			assert.are.same({ "ZMON", "SIBD", "SIBD" }, writes())
			assert.are.equal("BD", rcv.state.main.input)
			rcv:front_panel("SICD") -- once only
			advance(3000)
			assert.are.same({ "ZMON", "SIBD", "SIBD" }, writes())
			assert.are.equal("CD", rcv.state.main.input)
		end)

		it("I4: leaves a change later than 15 s after our ON alone", function()
			connect({ power = "standby" })
			cmd("CONNECT_OUTPUT", { OUTPUT = 4000 })
			cmd("SET_INPUT", { INPUT = 1003, OUTPUT = 2000 })
			advance(15500)
			rcv:front_panel("SICD")
			advance(3000)
			assert.are.same({ "ZMON", "SIBD" }, writes())
		end)

		it("I4: does not reselect an input that was asked before that ON", function()
			connect()
			cmd("SET_INPUT", { INPUT = 1003, OUTPUT = 2000 })
			advance(2000)
			rcv:front_panel("ZMOFF")
			advance(500)
			cmd("CONNECT_OUTPUT", { OUTPUT = 4000 })
			advance(2000)
			rcv:front_panel("SICD")
			advance(3000)
			assert.are.same({ "SIBD", "ZMON" }, writes())
		end)

		it("I4: the reselect works for Zone 2 too", function()
			connect()
			cmd("CONNECT_OUTPUT", { OUTPUT = 4001 })
			cmd("SET_INPUT", { INPUT = 3009, OUTPUT = 4001 })
			advance(5000) -- the power pause after Z2ON (#47)
			rcv:front_panel("Z2TUNER")
			advance(3000)
			assert.are.same({ "Z2ON", "Z2CD", "Z2CD" }, writes())
		end)
	end)

	-- -----------------------------------------------------------------
	-- 4.2 notifications

	describe("notifications (4.2, D3)", function()
		local rows = {
			{ panel = "MV50", command = "VOLUME_LEVEL_CHANGED", params = { LEVEL = 50, OUTPUT = 4000 } },
			{ panel = "Z250", z2 = true, command = "VOLUME_LEVEL_CHANGED", params = { LEVEL = 50, OUTPUT = 4001 } },
			{ panel = "MUON", command = "MUTE_CHANGED", params = { MUTE = "True", OUTPUT = 4000 } },
			{ panel = "Z2MUON", z2 = true, command = "MUTE_CHANGED", params = { MUTE = "True", OUTPUT = 4001 } },
			{ panel = "SIGAME", command = "INPUT_OUTPUT_CHANGED", params = { INPUT = 3004, OUTPUT = 4000 } },
			{ panel = "Z2GAME", z2 = true, command = "INPUT_OUTPUT_CHANGED", params = { INPUT = 3004, OUTPUT = 4001 } },
			{ panel = "SIBT", command = "INPUT_OUTPUT_CHANGED", params = { INPUT = 3013, OUTPUT = 4000 } },
			{ panel = "ZMOFF", command = "OFF", params = {} },
			{ panel = "Z2OFF", z2 = true, command = nil },
		}
		for _, row in ipairs(rows) do
			it("the receiver's " .. row.panel .. " -> " .. tostring(row.command), function()
				connect()
				if row.z2 then
					zone2_on()
				end
				rcv:front_panel(row.panel)
				advance(500)
				if row.command then
					assert.are.same(row.params, named(row.command)[1])
					assert.are.equal(5001, notes[1].binding)
				else
					assert.are.same({}, notes)
				end
				assert.are.same({}, writes())
			end)
		end

		it("main power on -> ON with an empty table", function()
			connect()
			rcv:front_panel("ZMOFF")
			advance(500)
			reset()
			rcv:front_panel("ZMON")
			advance(500)
			assert.are.same({ { binding = 5001, command = "ON", params = {}, at = notes[1].at } }, notes)
		end)

		it("sends nothing for an echo that changes nothing", function()
			connect()
			rcv:front_panel("MV40")
			rcv:front_panel("SISAT/CBL")
			advance(500)
			assert.are.same({}, named("VOLUME_LEVEL_CHANGED"))
			assert.are.same({}, named("INPUT_OUTPUT_CHANGED"))
		end)

		it("re-sends the main level when MVMAX changes", function()
			connect({}, { max_db = 18 })
			rcv:emit("MVMAX 60")
			advance(500)
			assert.are.same({ { LEVEL = 40, OUTPUT = 4000 } }, named("VOLUME_LEVEL_CHANGED"))
		end)

		it("sends the whole set once after the connect read, nothing during it (K30)", function()
			setup({ power = "on" }, {}, function(r)
				r:front_panel("SIBD")
				r:front_panel("MV455")
				r:front_panel("MUON")
				r:front_panel("Z2ON")
				r:front_panel("Z2CD")
				r:front_panel("Z230")
			end)
			advance(1500)
			assert.is_true(session:silent())
			assert.are.same({}, notes)
			advance(CONNECT_MS)
			local got = {}
			for _, n in ipairs(notes) do
				got[#got + 1] = { n.command, n.params }
			end
			assert.are.same({
				{ "ON", {} },
				{ "INPUT_OUTPUT_CHANGED", { INPUT = 3003, OUTPUT = 4000 } },
				{ "INPUT_OUTPUT_CHANGED", { INPUT = 1003, OUTPUT = 2000 } },
				{ "VOLUME_LEVEL_CHANGED", { LEVEL = 45, OUTPUT = 4000 } },
				{ "MUTE_CHANGED", { MUTE = "True", OUTPUT = 4000 } },
				{ "INPUT_OUTPUT_CHANGED", { INPUT = 3009, OUTPUT = 4001 } },
				{ "VOLUME_LEVEL_CHANGED", { LEVEL = 30, OUTPUT = 4001 } },
				{ "MUTE_CHANGED", { MUTE = "False", OUTPUT = 4001 } },
			}, got)
		end)

		it("tells OFF after the connect read of a receiver in standby", function()
			setup({ power = "standby" })
			advance(CONNECT_MS)
			assert.are.same({}, named("ON"))
			assert.are.same({ {} }, named("OFF"))
		end)

		it("sends the set again after every reconnect", function()
			connect()
			rcv:drop()
			advance(35000)
			assert.are.same({ {} }, named("ON"))
			assert.are.same({ { LEVEL = 40, OUTPUT = 4000 }, { LEVEL = 40, OUTPUT = 4001 } },
				named("VOLUME_LEVEL_CHANGED"))
		end)
	end)

	-- -----------------------------------------------------------------
	-- 4.3 rules that act by themselves, and the limits

	describe("limits (4.3, D14)", function()
		it("D14: sends the cap once when the receiver goes above it, at most once per 2 s", function()
			connect({}, { max_db = -20 })
			rcv:front_panel("MV70")
			advance(500)
			assert.are.same({ "MV60" }, writes())
			assert.are.equal(60, rcv.state.main.volume)
			assert.is_true(logged("info", "D14"))
			rcv:front_panel("MV70") -- within 2 s of the first enforcement
			advance(500)
			assert.are.same({ "MV60" }, writes())
			advance(1500)
			rcv:front_panel("MV71")
			advance(500)
			assert.are.same({ "MV60", "MV60" }, writes())
		end)

		it("D14: a receiver that refuses the cap cannot cause a loop", function()
			connect({}, { max_db = -20 })
			rcv:go_silent(true) -- it takes nothing; the spec speaks for it
			for i = 1, 20 do
				rcv:emit("MV" .. (70 + i % 2))
				advance(250)
			end
			local w = writes()
			assert.is_true(#w >= 2 and #w <= 3, #w .. " enforcements in 5 s")
		end)

		it("D14: does nothing with Enforce Max Volume off", function()
			connect({}, { max_db = -20, enforce_max = false })
			rcv:front_panel("MV70")
			advance(1000)
			assert.are.same({}, writes())
			assert.are.same({ LEVEL = 70, OUTPUT = 4000 }, last_note("VOLUME_LEVEL_CHANGED"))
		end)

		it("D14: the cap follows the receiver's MVMAX", function()
			connect({}, { max_db = 18 })
			rcv:emit("MVMAX 60")
			advance(200)
			rcv:front_panel("MV65")
			advance(1000)
			assert.are.same({ "MV60" }, writes())
		end)

		it("sends nothing while the link is down, and nothing of it after the reconnect", function()
			connect()
			rcv:unreachable(true)
			rcv:drop()
			advance(100)
			assert.are_not.equal("connected", session:link_state())
			local sent = #fake.sent
			for _, c in ipairs({
				{ "CONNECT_OUTPUT", { OUTPUT = 4001 } }, { "DISCONNECT_OUTPUT", { OUTPUT = 4000 } },
				{ "SET_INPUT", { INPUT = 3003, OUTPUT = 4000 } }, { "SET_VOLUME_LEVEL", { LEVEL = 10, OUTPUT = 4000 } },
				{ "PULSE_VOL_UP", { OUTPUT = 4000 } }, { "START_VOL_DOWN", { OUTPUT = 4000 } },
				{ "MUTE_ON", { OUTPUT = 4000 } }, { "MUTE_TOGGLE", { OUTPUT = 4000 } },
			}) do
				assert.are.equal("offline", cmd(c[1], c[2]))
			end
			advance(3000)
			assert.are.equal(sent, #fake.sent)
			rcv:unreachable(false)
			advance(60000)
			assert.are.equal("connected", session:link_state())
			assert.are.same({}, writes())
			assert.are.equal("on", rcv.state.main.power)
			assert.are.equal("off", rcv.state.zone2.power)
		end)

		it("ignores the other proxies' commands in stage 2", function()
			connect()
			assert.are.equal("ignored", proxy:command(5002, "PLAY", {}))
			for _, b in ipairs({ 5003, 5004 }) do -- their transport keys are PF11; the rest stays ignored
				assert.are.equal("ignored", proxy:command(b, "PULSE_VOL_UP", {}))
			end
			assert.are.equal("unknown", cmd("PULSE_BASS_UP"))
			advance(1000)
			assert.are.same({}, writes())
		end)

		it("stop() cancels every timer it armed and sends nothing more", function()
			connect({ power = "standby" })
			cmd("SET_INPUT", { INPUT = 3009, OUTPUT = 4001 }) -- held for Zone 2
			cmd("CONNECT_OUTPUT", { OUTPUT = 4000 })
			advance(3000)
			cmd("START_VOL_UP", { OUTPUT = 4000 })
			advance(100)
			assert.is_true(#timers >= 2)
			proxy:stop()
			for i, t in ipairs(timers) do
				assert.is_true(t.fired or t.handle.cancelled == true, "timer " .. i .. " still armed")
			end
			reset()
			rcv:front_panel("MV50")
			advance(20000)
			assert.are.same({}, notes)
			assert.are.equal("stopped", cmd("PULSE_VOL_UP", { OUTPUT = 4000 }))
		end)
	end)
	describe("review of #15", function()
		it("drops a waiting standby when the room turns back on", function()
			connect({ power = "on" }, { standby_all_off = true })
			cmd("SET_INPUT", { INPUT = 3002, OUTPUT = 4000 })
			cmd("DISCONNECT_OUTPUT", { OUTPUT = 4000 })
			cmd("CONNECT_OUTPUT", { OUTPUT = 4000 })
			advance(10000)
			assert.are.equal(0, count(writes(), "PWSTANDBY"))
		end)

		it("leaves zone power alone when only the video path is disconnected", function()
			connect({ power = "on" })
			assert.are.equal("video output only", cmd("DISCONNECT_OUTPUT", { OUTPUT = 2000 }))
			advance(2000)
			assert.are.equal(0, count(writes(), "ZMOFF"))
		end)

		-- PF8 (#52): a written departure from the stock driver, which ramps until STOP.
		it("ends a ramp whose STOP never comes after 30 s", function()
			connect({ power = "on" }, { max_db = 18, step_main = 0.5, ramp_ms = 500 })
			cmd("SET_VOLUME_LEVEL", { LEVEL = 64, OUTPUT = 4000 })
			advance(2000)
			reset()
			cmd("START_VOL_UP", { OUTPUT = 4000 })
			advance(20000)
			assert.is_not_nil(proxy.ramps[0], "still ramping after 20 s")
			advance(15000)
			local n = #writes()
			assert.is_true(n > 40 and n <= 61, "ramp writes " .. n)
			assert.is_nil(proxy.ramps[0])
			assert.is_true(session:state():get("main.volume") < 98, "the guard ended it, not the cap")
			advance(5000)
			assert.are.equal(n, #writes())
		end)
	end)
	-- -----------------------------------------------------------------
	-- avrsim round 4 (docs/avrsim-model.md section 8): each spec fails without its fix

	describe("avrsim findings (#15)", function()
		-- A session stand-in whose state the spec sets without telling the proxy, as the silent
		-- connect read does. It records every ask and keeps the waiting ones by key.
		local st, asks, waiting

		-- the commands asked for, background reads left out
		local function sets()
			local out = {}
			for _, c in ipairs(asks) do
				if not c:match("%?$") then
					out[#out + 1] = c
				end
			end
			return out
		end

		local function stub_session()
			for _, m in ipairs(MODULES) do
				package.loaded[m] = nil
			end
			fake = fake_c4.install({})
			st, asks, waiting, notes, timers = {}, {}, {}, {}, {}
			props = { max_db = 0, enforce_max = true, step_main = 1, step_z2 = 1, standby_all_off = false }
			local function push(c, meta)
				asks[#asks + 1] = c
				waiting[#waiting + 1] = { cmd = c, key = meta and meta.key }
			end
			session = {
				state = function()
					return { get = function(_, path)
						return st[path]
					end }
				end,
				link_state = function()
					return "connected"
				end,
				set = function(_, c, meta)
					push(c, meta)
				end,
				send = function(_, c, meta)
					push(c, meta)
				end,
				queued = function()
					return false
				end,
				drop = function(_, key)
					for i, w in ipairs(waiting) do
						if w.key == key then
							table.remove(waiting, i)
							return true
						end
					end
					return false
				end,
				stop = function() end,
			}
			proxy = require("dn.avproxy").new(fake.deps(), session, function(binding, command, params)
				notes[#notes + 1] = { binding = binding, command = command, params = params }
			end, function()
				return props
			end)
		end

		local function last_ask(prefix)
			for i = #asks, 1, -1 do
				if asks[i]:sub(1, #prefix) == prefix and not asks[i]:match("^MU") then
					return asks[i]
				end
			end
			return nil
		end

		it("R1: a hold released after the connect read does not overwrite a newer direct level", function()
			stub_session()
			assert.are.equal("held", cmd("SET_VOLUME_LEVEL", { LEVEL = 20, OUTPUT = 4000 }))
			st["main.power"], st["main.volume"] = "on", 40 -- the read reports main on, silently
			assert.are.equal("sent", cmd("SET_VOLUME_LEVEL", { LEVEL = 60, OUTPUT = 4000 }))
			proxy:on_probe_done()
			assert.are.equal("MV60", last_ask("MV")) -- the newer level 60; the held 20 would be MV20
		end)

		it("R1: the same for a held input and a held mute", function()
			stub_session()
			cmd("SET_INPUT", { INPUT = 3003, OUTPUT = 4000 })
			cmd("MUTE_ON", { OUTPUT = 4000 })
			st["main.power"] = "on"
			cmd("SET_INPUT", { INPUT = 3009, OUTPUT = 4000 })
			cmd("MUTE_OFF", { OUTPUT = 4000 })
			proxy:on_probe_done()
			assert.are.same({ "SICD", "MUOFF" }, asks)
		end)

		it("R2: DISCONNECT_OUTPUT withdraws the zone's waiting volume, input and mute", function()
			connect({ power = "on" })
			cmd("MUTE_ON", { OUTPUT = 4000 })
			advance(300) -- it goes out after the spacing; the next ones wait theirs
			cmd("SET_VOLUME_LEVEL", { LEVEL = 30, OUTPUT = 4000 })
			cmd("SET_INPUT", { INPUT = 3003, OUTPUT = 4000 })
			cmd("DISCONNECT_OUTPUT", { OUTPUT = 4000 })
			advance(5000)
			assert.are.same({ "MUON", "ZMOFF" }, writes())
		end)

		it("R3: CONNECT_OUTPUT does not extend a hold past 15 s from the ask", function()
			stub_session()
			st["main.power"] = "off"
			assert.are.equal("held", cmd("SET_VOLUME_LEVEL", { LEVEL = 20, OUTPUT = 4000 }))
			advance(10000)
			assert.are.equal("sent", cmd("CONNECT_OUTPUT", { OUTPUT = 4000 }))
			advance(6000) -- 16 s after the ask
			st["main.power"] = "on"
			proxy:on_change("main.power", "on")
			assert.are.same({ "ZMON" }, sets())
			assert.is_true(logged("info", "dropped held"))
		end)

		it("R3: neither does the D13 retry", function()
			stub_session()
			st["main.power"] = "off"
			cmd("CONNECT_OUTPUT", { OUTPUT = 4000 })
			cmd("SET_INPUT", { INPUT = 3003, OUTPUT = 4000 })
			advance(10000)
			proxy:on_change("main.power", "off") -- D13: our ON once more
			advance(6000)
			st["main.power"] = "on"
			proxy:on_change("main.power", "on")
			assert.are.same({ "ZMON", "ZMON" }, sets())
		end)

		it("R7: a zone reported on during a long connect read gets its hold at the deadline", function()
			stub_session()
			cmd("SET_INPUT", { INPUT = 3003, OUTPUT = 4000 })
			st["main.power"] = "on" -- silently; the read is still running at 15 s
			advance(14999)
			assert.are.same({}, asks)
			advance(1)
			assert.are.same({ "SIBD" }, asks)
		end)

		it("R4: a new Max Volume re-sends both levels", function()
			connect({ power = "on" })
			zone2_on()
			props.max_db = -40
			proxy:refresh() -- the level no longer scales with the cap (#18): the same levels, re-sent
			assert.are.same({ { LEVEL = 40, OUTPUT = 4000 }, { LEVEL = 40, OUTPUT = 4001 } },
				named("VOLUME_LEVEL_CHANGED"))
		end)

		it("R5: a waiting volume above a lowered Max Volume goes out at the new cap", function()
			connect({ power = "on" }, { enforce_max = false })
			cmd("MUTE_ON", { OUTPUT = 4000 })
			cmd("SET_VOLUME_LEVEL", { LEVEL = 100, OUTPUT = 4000 }) -- MV80, still waiting
			props.max_db = -20
			proxy:refresh()
			advance(3000)
			assert.are.same({ "MUON", "MV60" }, writes())
		end)

		it("R5 (#18): a lowered cap catches a repeat still waiting after the first one's echo", function()
			stub_session()
			props.max_db, props.enforce_max = 18, false
			st["main.power"] = "on"
			assert.are.equal("sent", cmd("SET_VOLUME_LEVEL", { LEVEL = 60, OUTPUT = 4000 }))
			table.remove(waiting, 1) -- written
			assert.are.equal("sent", cmd("SET_VOLUME_LEVEL", { LEVEL = 60, OUTPUT = 4000 })) -- waits
			st["main.volume"] = 60
			proxy:on_change("main.volume", 60) -- the first write's echo clears the target
			props.max_db = -30
			proxy:refresh()
			assert.are.equal("MV50", last_ask("MV"))
			assert.are.equal(1, #waiting)
		end)

		it("R5: with Enforce Max Volume, main above a lowered cap gets the cap", function()
			connect({ power = "on" })
			props.max_db = -50
			proxy:refresh()
			advance(1000)
			assert.are.same({ "MV30" }, writes())
		end)

		it("R9: a late report of our earlier ON does not make the next CONNECT_OUTPUT a no-op", function()
			stub_session()
			st["main.power"] = "on"
			cmd("DISCONNECT_OUTPUT", { OUTPUT = 4000 })
			proxy:on_change("main.power", "on") -- the answer to an ON sent before the OFF
			assert.are.equal("sent", cmd("CONNECT_OUTPUT", { OUTPUT = 4000 }))
			assert.are.same({ "ZMOFF", "ZMON" }, asks)
		end)
	end)

	-- -----------------------------------------------------------------
	-- stock parity (docs/parity-fixes-design.md PF8-PF11)

	-- Every line the receiver received since the mark, queries included.
	local function lines_since_mark()
		local out = {}
		for i = mark + 1, #rcv:log() do
			local e = rcv:log()[i]
			if e.dir == "rx" then
				out[#out + 1] = e.line
			end
		end
		return out
	end

	local function index_of(list, value)
		for i, v in ipairs(list) do
			if v == value then
				return i
			end
		end
		return nil
	end

	describe("PF8 volume (#52)", function()
		it("reports an MV 99 as level 0", function()
			connect({}, { max_db = 18, enforce_max = false })
			rcv:emit("MV99")
			advance(500)
			assert.are.same({ LEVEL = 0, OUTPUT = 4000 }, last_note("VOLUME_LEVEL_CHANGED"))
		end)

		it("still reports MV 98 as 100", function()
			connect({}, { max_db = 18, enforce_max = false })
			rcv:emit("MV98")
			advance(500)
			assert.are.same({ LEVEL = 100, OUTPUT = 4000 }, last_note("VOLUME_LEVEL_CHANGED"))
		end)
	end)

	describe("PF9 power (#53)", function()
		local MAIN_READS = { "ZM?", "SI?", "MV?", "MU?" }

		local function reads_of(list)
			local out = {}
			for _, l in ipairs(list) do
				if l:match("%?$") then
					out[#out + 1] = l
				end
			end
			return out
		end

		it("reads the main zone after our own ON is echoed", function()
			connect()
			rcv:front_panel("ZMOFF")
			advance(500)
			reset()
			assert.are.equal("sent", cmd("CONNECT_OUTPUT", { OUTPUT = 4000 }))
			advance(5000)
			local lines = lines_since_mark()
			assert.are.equal("ZMON", lines[1])
			assert.are.same(MAIN_READS, reads_of(lines))
			for _, q in ipairs(MAIN_READS) do
				assert.is_true(index_of(lines, q) > 1, q .. " after the ON")
			end
		end)

		it("reads Zone 2's power and mute after its ON is echoed", function()
			connect()
			reset()
			assert.are.equal("sent", cmd("CONNECT_OUTPUT", { OUTPUT = 4001 }))
			advance(5000)
			local lines = lines_since_mark()
			assert.are.equal("Z2ON", lines[1])
			assert.are.same({ "Z2?", "Z2MU?" }, reads_of(lines))
		end)

		it("reads nothing for a zone that was switched on elsewhere", function()
			connect()
			rcv:front_panel("ZMOFF")
			advance(500)
			reset()
			rcv:front_panel("ZMON")
			advance(5000)
			assert.are.same({}, reads_of(lines_since_mark()))
		end)

		it("reads at low priority: a volume tap goes ahead of the waiting reads", function()
			connect()
			rcv:front_panel("ZMOFF")
			advance(500)
			reset()
			cmd("CONNECT_OUTPUT", { OUTPUT = 4000 })
			local waited = 0
			while session:state():get("main.power") ~= "on" and waited < 3000 do
				advance(50)
				waited = waited + 50
			end
			assert.are.equal("on", session:state():get("main.power"))
			cmd("PULSE_VOL_UP", { OUTPUT = 4000 })
			advance(5000)
			local lines = lines_since_mark()
			local tap
			for i, l in ipairs(lines) do
				if l:match("^MV%d") then
					tap = i
				end
			end
			assert.is_not_nil(tap, "the tap was sent")
			assert.is_true(tap < index_of(lines, "ZM?"), "the tap is ahead of the reads")
		end)

		it("queues the reads once per zone and withdraws them with the zone's OFF", function()
			connect()
			rcv:front_panel("ZMOFF")
			advance(500)
			reset()
			cmd("CONNECT_OUTPUT", { OUTPUT = 4000 })
			local waited = 0
			while session:state():get("main.power") ~= "on" and waited < 3000 do
				advance(50)
				waited = waited + 50
			end
			cmd("DISCONNECT_OUTPUT", { OUTPUT = 4000 })
			advance(5000)
			assert.are.same({}, reads_of(lines_since_mark()))
		end)

		it("tells the receiver proxy OFF when the unit goes to standby and ON when it wakes", function()
			connect()
			rcv:emit("PWSTANDBY")
			advance(500)
			assert.are.same({ {} }, named("OFF"))
			assert.are.same({}, named("ON"))
			reset()
			rcv:emit("PWON")
			advance(500)
			assert.are.same({ {} }, named("ON"))
		end)

		it("says OFF for a unit in standby even when no ZMOFF ever arrives", function()
			connect()
			assert.are.equal("on", session:state():get("main.power"))
			rcv:emit("PWSTANDBY")
			advance(500)
			assert.are.equal(1, #named("OFF"))
		end)

		it("keeps the main zone's feedback: ZMOFF is OFF while the unit stays on", function()
			connect()
			rcv:front_panel("ZMOFF")
			advance(500)
			assert.are.same({ {} }, named("OFF"))
			rcv:front_panel("ZMON")
			advance(500)
			assert.are.same({ {} }, named("ON"))
		end)

		it("sends one ON when PW and ZM arrive together", function()
			connect({ power = "standby" })
			reset()
			rcv:emit("PWON")
			rcv:emit("ZMON")
			advance(500)
			assert.are.equal(1, #named("ON"))
		end)
	end)

	describe("PF10 menu keys (#55)", function()
		local rows = {
			{ "MENU", "MNMEN ON" }, { "RECALL", "MNRTN" }, { "CANCEL", "MNRTN" }, { "GUIDE", "MNOPT" },
			{ "INFO", "MNINF" }, { "ENTER", "MNENT" }, { "UP", "MNCUP" }, { "DOWN", "MNCDN" },
			{ "LEFT", "MNCLT" }, { "RIGHT", "MNCRT" },
		}
		for _, row in ipairs(rows) do
			it(row[1] .. " on 5001 sends " .. row[2] .. " with no echo wait", function()
				connect()
				assert.are.equal("sent", cmd(row[1], {}))
				advance(10000)
				assert.are.same({ row[2] }, writes())
				assert.are.same({}, refused)
			end)
		end

		it("sends the main zone's menu key whatever output the key names", function()
			connect()
			assert.are.equal("sent", cmd("UP", { OUTPUT = 4001 }))
			advance(1000)
			assert.are.same({ "MNCUP" }, writes())
		end)

		it("keeps each press: five cursor presses a second apart are five commands", function()
			connect()
			for _ = 1, 5 do
				cmd("DOWN", {})
				advance(1000)
			end
			assert.are.equal(5, count(writes(), "MNCDN"))
		end)

		it("leaves digits, STAR and POUND out", function()
			connect()
			for _, k in ipairs({ "NUMBER_1", "STAR", "POUND" }) do
				assert.are.equal("unknown", cmd(k, {}))
			end
			advance(2000)
			assert.are.same({}, writes())
		end)

		it("sends nothing while the receiver is not connected", function()
			connect()
			rcv:drop()
			assert.are.equal("offline", cmd("UP", {}))
		end)
	end)

	describe("PF11 transport keys (#54)", function()
		local keys = {
			{ "PLAY", "NS9A" }, { "PAUSE", "NS9B" }, { "STOP", "NS9C" }, { "SKIP_FWD", "NS9D" },
			{ "SKIP_REV", "NS9E" },
		}

		local function key(binding, name)
			return proxy:command(binding, name, {})
		end

		for _, row in ipairs(keys) do
			it(row[1] .. " on 5003 sends " .. row[2] .. " while HEOS Music is the input", function()
				connect()
				rcv:front_panel("SINET")
				advance(500)
				reset()
				assert.are.equal("sent", key(5003, row[1]))
				advance(2000)
				assert.are.same({ row[2] }, writes())
			end)

			it(row[1] .. " on 5004 sends " .. row[2] .. " while Bluetooth is the input", function()
				connect()
				rcv:front_panel("SIBT")
				advance(500)
				reset()
				assert.are.equal("sent", key(5004, row[1]))
				advance(2000)
				assert.are.same({ row[2] }, writes())
			end)
		end

		it("sends the Bluetooth keys when the receiver reports our Bluetooth as NET (R37)", function()
			connect({ inputs = { "CD", "BD", "SAT/CBL", "NET", "TUNER" } })
			cmd("SET_INPUT", { INPUT = 3013, OUTPUT = 4000 })
			advance(1000)
			rcv:emit("SINET") -- this receiver does not know BT and answers NET
			advance(500)
			assert.are.equal("NET", session:state():get("main.input"))
			reset()
			assert.are.equal("sent", key(5004, "PAUSE"))
			assert.are.equal("dropped", key(5003, "PAUSE"))
			advance(2000)
			assert.are.same({ "NS9B" }, writes())
		end)

		it("drops a key whose source is not the main zone's input, and logs it", function()
			connect()
			rcv:front_panel("SICD")
			advance(500)
			reset()
			assert.are.equal("dropped", key(5003, "PLAY"))
			assert.are.equal("dropped", key(5004, "PLAY"))
			advance(2000)
			assert.are.same({}, writes())
			assert.is_true(logged("info", "PLAY on binding 5004 dropped"))
		end)

		it("drops the HEOS keys while Bluetooth is the input and the Bluetooth keys while HEOS is", function()
			connect()
			rcv:front_panel("SIBT")
			advance(500)
			reset()
			assert.are.equal("dropped", key(5003, "PLAY"))
			rcv:front_panel("SINET")
			advance(500)
			assert.are.equal("dropped", key(5004, "PLAY"))
			advance(2000)
			assert.are.same({}, writes())
		end)

		it("drops a key while the main zone is off", function()
			connect()
			rcv:front_panel("SINET")
			rcv:front_panel("ZMOFF")
			advance(500)
			reset()
			assert.are.equal("dropped", key(5003, "PLAY"))
			advance(1000)
			assert.are.same({}, writes())
		end)

		it("does not send a key while the receiver is not connected", function()
			connect()
			rcv:front_panel("SINET")
			advance(500)
			rcv:drop()
			assert.are.equal("offline", key(5003, "PLAY"))
		end)
	end)

	-- -----------------------------------------------------------------
	-- the follow-ups (docs/followups-design.md FU4-FU8)

	describe("GET_IS_MUTED (FU4, #39.2)", function()
		it("answers with the output's mute notification, from the receiver's report", function()
			connect()
			rcv:front_panel("MUON")
			advance(500)
			reset()
			assert.are.equal("sent", cmd("GET_IS_MUTED", { OUTPUT = 4000 }))
			assert.are.same({ { MUTE = "True", OUTPUT = 4000 } }, named("MUTE_CHANGED"))
			assert.are.equal(5001, notes[1].binding)
			advance(2000)
			assert.are.same({}, writes())
		end)

		it("answers for the Zone 2 output with Zone 2's mute", function()
			connect()
			rcv:front_panel("MUON")
			advance(500)
			reset()
			cmd("GET_IS_MUTED", { OUTPUT = 4001 })
			assert.are.same({ { MUTE = "False", OUTPUT = 4001 } }, named("MUTE_CHANGED"))
		end)

		it("means the main zone when no output is named", function()
			connect()
			cmd("GET_IS_MUTED", {})
			assert.are.same({ { MUTE = "False", OUTPUT = 4000 } }, named("MUTE_CHANGED"))
		end)

		it("sends nothing while the mute is unknown", function()
			connect({ zone2_available = false })
			assert.is_nil(session:state():get("zone2.mute"))
			assert.are.equal("unknown", cmd("GET_IS_MUTED", { OUTPUT = 4001 }))
			assert.are.same({}, notes)
		end)

		it("sends nothing while the receiver is not connected", function()
			connect()
			rcv:drop()
			assert.are.equal("offline", cmd("GET_IS_MUTED", { OUTPUT = 4000 }))
			assert.are.same({}, notes)
		end)
	end)

	describe("the level again after the D13 retry (FU5, #17)", function()
		it("sends the last level asked once the retried zone is on, when the receiver lost it", function()
			connect()
			cmd("CONNECT_OUTPUT", { OUTPUT = 4001 })
			advance(2000)
			cmd("SET_VOLUME_LEVEL", { LEVEL = 33, OUTPUT = 4001 })
			rcv:go_silent(true) -- the level is written but the receiver drops it
			advance(3000) -- past the power pause
			rcv:resume()
			assert.are.same({ "Z2ON", "Z233" }, writes())
			assert.are_not.equal(33, rcv.state.zone2.volume)
			rcv:front_panel("Z2OFF") -- the zone drops by itself
			advance(9000)
			assert.are.same({ "Z2ON", "Z233", "Z2ON", "Z233" }, writes())
			assert.are.equal(33, rcv.state.zone2.volume)
		end)

		it("never writes a queued level to the zone that dropped, nor twice (#66 review)", function()
			connect()
			cmd("CONNECT_OUTPUT", { OUTPUT = 4001 })
			advance(600) -- the zone reports on; the power pause still runs
			cmd("SET_VOLUME_LEVEL", { LEVEL = 33, OUTPUT = 4001 })
			advance(300)
			rcv:front_panel("Z2OFF") -- dropped within the pause, the level still queued
			advance(12000)
			assert.are.same({ "Z2ON", "Z2ON", "Z233" }, writes()) -- the level only after the retried ON
			assert.are.equal(33, rcv.state.zone2.volume)
		end)

		it("does not send the level again when the receiver already reports it", function()
			connect()
			cmd("CONNECT_OUTPUT", { OUTPUT = 4001 })
			advance(2000)
			cmd("SET_VOLUME_LEVEL", { LEVEL = 33, OUTPUT = 4001 })
			advance(3000)
			assert.are.equal(33, rcv.state.zone2.volume) -- taken and reported
			rcv:front_panel("Z2OFF")
			advance(9000)
			assert.are.same({ "Z2ON", "Z233", "Z2ON" }, writes())
		end)

		it("never sends a ramp step again: only a level the user asked for", function()
			connect()
			cmd("CONNECT_OUTPUT", { OUTPUT = 4001 })
			advance(5000)
			cmd("START_VOL_UP", { OUTPUT = 4001 })
			rcv:go_silent(true) -- the ramp's first step is lost
			advance(300)
			rcv:resume()
			cmd("STOP_VOL_UP", { OUTPUT = 4001 })
			rcv:front_panel("Z2OFF")
			advance(9000)
			local steps = 0
			for _, w in ipairs(writes()) do
				if w:match("^Z2%d") then
					steps = steps + 1
				end
			end
			assert.are.equal(1, steps)
		end)

		it("holds the level until the zone reports on, and drops it when it never does", function()
			connect()
			cmd("CONNECT_OUTPUT", { OUTPUT = 4001 })
			advance(2000)
			cmd("SET_VOLUME_LEVEL", { LEVEL = 33, OUTPUT = 4001 })
			advance(3000)
			rcv:emit("Z2OFF")
			rcv:go_silent(true) -- the retry's ON goes out, its echo is lost: the zone is never reported on
			advance(10000)
			rcv:resume()
			advance(9000)
			assert.are.same({ "Z2ON", "Z233", "Z2ON" }, writes()) -- the level was held, not sent
			assert.is_true(logged("info", "dropped held"))
		end)

		it("sends the main zone's half-dB level as it was asked", function()
			connect({}, { step_main = 0.5 })
			rcv:front_panel("ZMOFF")
			advance(500)
			reset()
			cmd("CONNECT_OUTPUT", { OUTPUT = 4000 })
			advance(2000)
			cmd("PULSE_VOL_UP", { OUTPUT = 4000 })
			rcv:go_silent(true) -- the receiver drops the level
			advance(5000)
			rcv:resume()
			local first = writes()
			assert.are.same({ "ZMON", "MV405" }, first)
			rcv:front_panel("ZMOFF")
			advance(9000)
			assert.are.same({ "ZMON", "MV405", "ZMON", "MV405" }, writes())
		end)

		it("does not send a level asked before our ON", function()
			connect()
			zone2_on()
			cmd("SET_VOLUME_LEVEL", { LEVEL = 20, OUTPUT = 4001 })
			advance(1000)
			cmd("DISCONNECT_OUTPUT", { OUTPUT = 4001 })
			advance(2000)
			cmd("CONNECT_OUTPUT", { OUTPUT = 4001 })
			advance(2000)
			rcv:front_panel("Z2OFF")
			advance(9000)
			reset()
			advance(100)
			local sent = 0
			for _, l in ipairs(rcv:log()) do
				if l.dir == "rx" and l.line == "Z220" then
					sent = sent + 1
				end
			end
			assert.are.equal(1, sent) -- only the original ask
		end)

		it("sends a newer level asked while the retried zone boots, not the old one", function()
			connect()
			cmd("CONNECT_OUTPUT", { OUTPUT = 4001 })
			advance(2000)
			cmd("SET_VOLUME_LEVEL", { LEVEL = 33, OUTPUT = 4001 })
			advance(3000)
			rcv:go_silent(true)
			rcv:front_panel("Z2OFF")
			advance(100)
			cmd("SET_VOLUME_LEVEL", { LEVEL = 40, OUTPUT = 4001 })
			rcv:resume()
			advance(9000)
			local w = writes()
			assert.are.equal("Z240", w[#w])
			assert.are.equal(0, count(w, "Z233") - 1)
		end)
	end)

	describe("held keys are coalesced (FU6, #61 m1)", function()
		it("sends one cursor key for a burst inside the spacing, and nothing after the queue drains", function()
			connect()
			for _ = 1, 20 do
				cmd("DOWN", {})
			end
			advance(10000)
			assert.are.same({ "MNCDN" }, writes())
		end)

		it("keeps different keys apart", function()
			connect()
			cmd("UP", {})
			cmd("DOWN", {})
			cmd("UP", {})
			advance(3000)
			assert.are.same({ "MNCUP", "MNCDN" }, writes())
		end)

		it("holds a key that rolls on every 50 ms to about one command per spacing", function()
			connect()
			for _ = 1, 40 do
				cmd("RIGHT", {})
				advance(50)
			end
			advance(5000)
			local n = count(writes(), "MNCRT")
			assert.is_true(n >= 7 and n <= 9, "sent " .. n)
		end)

		it("coalesces the transport keys the same way", function()
			connect()
			rcv:front_panel("SINET")
			advance(500)
			reset()
			for _ = 1, 6 do
				proxy:command(5003, "SKIP_FWD", {})
			end
			advance(5000)
			assert.are.same({ "NS9D" }, writes())
		end)
	end)

	describe("power words use the unit first (FU7, #61 m2)", function()
		it("says OFF at the end of the connect read for a unit in standby, whatever main.power says", function()
			connect()
			assert.are.equal("on", session:state():get("main.power"))
			rcv:emit("PWSTANDBY")
			advance(500)
			assert.are.equal("on", session:state():get("main.power")) -- stale
			reset()
			proxy:on_probe_done()
			assert.are.same({ {} }, named("OFF"))
			assert.are.same({}, named("ON"))
		end)

		it("does not send ON for a PWON that leaves the main zone reported off", function()
			connect()
			rcv:front_panel("ZMOFF")
			advance(500)
			rcv:emit("PWSTANDBY")
			advance(500)
			reset()
			rcv:emit("PWON") -- the wake; the main zone stays reported off
			assert.are.same({}, named("ON"))
			rcv:front_panel("ZMON") -- the main zone coming on is what says ON
			advance(500)
			assert.are.same({ {} }, named("ON"))
		end)

		it("still says ON for a PWON when the main zone is reported on", function()
			connect()
			rcv:emit("PWSTANDBY")
			advance(500)
			reset()
			rcv:emit("PWON")
			advance(500)
			assert.are.same({ {} }, named("ON"))
		end)
	end)

	describe("a ramp tick and the queue (FU8, #61 m3)", function()
		-- Command Spacing 1000 ms is longer than the 250 ms ramp rate
		local function slow()
			connect({ volume = 50 }, { step_main = 1 })
			session:set_timing({ spacing_ms = 1000 })
		end

		it("never pushes a new level while the last one is still queued", function()
			slow()
			cmd("START_VOL_UP", { OUTPUT = 4000 })
			advance(900)
			assert.are.same({}, writes())
			assert.are.equal(52, proxy.tgt[0].half / 2) -- not MV58: the target did not run ahead of the wire
			advance(200)
			assert.are.same({ "MV52" }, writes())
		end)

		it("goes on with the next level once the last one is written", function()
			slow()
			cmd("START_VOL_UP", { OUTPUT = 4000 })
			advance(3100) -- a heartbeat may take one slot, so allow for it
			cmd("STOP_VOL_UP", { OUTPUT = 4000 })
			advance(5000)
			local levels = {}
			for _, l in ipairs(writes()) do
				if l:match("^MV") then
					levels[#levels + 1] = tonumber(l:sub(3))
				end
			end
			assert.is_true(#levels >= 2)
			for i, v in ipairs(levels) do
				assert.are.equal(50 + 2 * i, v) -- every step goes out, none is skipped
			end
		end)

		it("drops the level still queued at STOP", function()
			slow()
			cmd("START_VOL_UP", { OUTPUT = 4000 })
			advance(1100) -- MV52 written, MV54 queued at 1000
			cmd("STOP_VOL_UP", { OUTPUT = 4000 })
			advance(5000)
			assert.are.same({ "MV52" }, writes())
			assert.is_nil(proxy.tgt[0])
			assert.is_nil(proxy.asked[0])
		end)

		it("drops the ramp's last level at STOP even when the ramp already ended at the cap (#67)", function()
			connect({ volume = 76 }, { step_main = 1, max_db = -2 })
			session:set_timing({ spacing_ms = 1000 })
			cmd("START_VOL_UP", { OUTPUT = 4000 })
			for _ = 1, 100 do -- until the tick that queues MV78, the cap, ends the ramp by itself
				if not proxy.ramps[0] then
					break
				end
				advance(50)
			end
			assert.is_nil(proxy.ramps[0])
			assert.is_true(proxy.waiting[0] == true, "the cap level is still queued")
			cmd("STOP_VOL_UP", { OUTPUT = 4000 })
			advance(5000)
			assert.are.same({ "MV77" }, writes())
		end)

		it("leaves a level queued by a tap alone when no ramp runs", function()
			slow()
			cmd("PULSE_VOL_UP", { OUTPUT = 4000 })
			cmd("STOP_VOL_UP", { OUTPUT = 4000 })
			advance(3000)
			assert.are.same({ "MV51" }, writes())
		end)

		it("keeps the default ramp (spacing = ramp rate) one level per tick", function()
			connect({ volume = 76 }, { max_db = 0 })
			cmd("START_VOL_UP", { OUTPUT = 4000 })
			advance(1100)
			assert.are.same({ "MV77", "MV78", "MV79", "MV80" }, writes())
			cmd("STOP_VOL_UP", { OUTPUT = 4000 })
		end)

		it("drops a Zone 2 level at STOP the same way", function()
			slow()
			zone2_on()
			cmd("START_VOL_UP", { OUTPUT = 4001 })
			advance(1100)
			local first = writes()
			cmd("STOP_VOL_UP", { OUTPUT = 4001 })
			advance(5000)
			assert.are.same(first, writes())
		end)
	end)
end)
