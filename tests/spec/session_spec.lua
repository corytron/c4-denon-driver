-- RealAVR: end-to-end specs of the session through driver.lua, the fake runtime and the fake receiver.
-- Copyright 2026 Cory Fair. Apache-2.0.

local fake_c4 = require("helpers.fake_c4")
local fake_receiver = require("helpers.fake_receiver")

local function fresh_modules()
	for _, m in ipairs({ "dn.log", "dn.runtime", "dn.session", "dn.link", "dn.queue", "dn.parser", "dn.state" }) do
		package.loaded[m] = nil
	end
end

local function writes(rcv)
	local out = {}
	for _, e in ipairs(rcv:log()) do
		if e.dir == "rx" then
			table.insert(out, e)
		end
	end
	return out
end

local function last_update(fake, name)
	local v
	for _, u in ipairs(fake.updates) do
		if u.name == name then
			v = u.value
		end
	end
	return v
end

describe("session through driver.lua", function()
	local fake, rcv

	local function boot(rcv_opts, install_opts)
		fresh_modules()
		install_opts = install_opts or {}
		fake = fake_c4.install(install_opts)
		rcv = fake_receiver.new(fake.clock, rcv_opts or {})
		fake:attach_receiver(rcv)
		dofile("src/realavr_x2600h/driver.lua")
		OnDriverInit()
		OnDriverLateInit()
	end

	after_each(function()
		if OnDriverDestroyed then
			OnDriverDestroyed()
		end
		fake_c4.uninstall(fake)
	end)

	it("connects, reads the receiver silently and ends connected", function()
		boot({ power = "on" })
		fake.clock:advance(10000)
		assert.are.equal("Connected", last_update(fake, "Connection"))
		local session = require("dn.session")
		assert.is_true(#writes(rcv) >= #session.PROBE)
		local st = rcv:log()
		assert.is_truthy(#st > 0)
	end)

	it("never sends two commands closer than the spacing", function()
		boot({ power = "on" })
		fake.clock:advance(10000)
		local w = writes(rcv)
		for i = 2, #w do
			assert.is_true(w[i].at - w[i - 1].at >= 100, "gap " .. (w[i].at - w[i - 1].at) .. " at write " .. i)
		end
	end)

	it("survives chunks split at random points", function()
		boot({ power = "on" }, { split_seed = 7 })
		fake.clock:advance(10000)
		assert.are.equal("Connected", last_update(fake, "Connection"))
	end)

	it("reports Lost after the receiver goes silent, then reconnects", function()
		boot({ power = "on" })
		fake.clock:advance(10000)
		rcv:go_silent(true)
		local before = #fake.updates
		fake.clock:advance(95000)
		local saw_lost = false
		for i = before + 1, #fake.updates do
			local u = fake.updates[i]
			if u.name == "Connection" and u.value == "Lost" then
				saw_lost = true
				assert.is_true(u.at - 10000 >= 60000, "lost too early at " .. u.at)
			end
		end
		assert.is_true(saw_lost)
		rcv:resume()
		fake.clock:advance(10000)
		assert.are.equal("Connected", last_update(fake, "Connection"))
	end)

	it("shows Refused when another client holds the socket", function()
		boot({ power = "on" })
		rcv:refuse_next(2)
		fake.clock:advance(8000)
		assert.are.equal("Refused: another client may hold the receiver", last_update(fake, "Connection"))
	end)

	describe("identity and SDDP (stage 3b)", function()
		local function boot_with(rcv_opts, persist)
			boot(rcv_opts, { persist = persist })
			fake.clock:advance(10000)
		end

		local function wrote(line)
			for _, e in ipairs(writes(rcv)) do
				if e.line == line then
					return true
				end
			end
			return false
		end

		it("registers for OnSDDPDeviceStatus on its own device", function()
			boot_with({ power = "on" })
			assert.are.same({ id = 78, device = 0 }, { id = fake.system_events[1].id, device = fake.system_events[1].device })
		end)

		it("shows model, serial and firmware and claims the receiver", function()
			boot_with({ power = "on" })
			assert.are.equal("AVR-X2600H, serial confirmed", last_update(fake, "Receiver Identity"))
			assert.are.equal("AVR-X2600H", last_update(fake, "Model"))
			assert.are.equal("DNTEST0000001", last_update(fake, "Serial Number"))
			assert.are.equal("1000-0000-0000-0000", last_update(fake, "Firmware"))
			assert.are.equal("DNTEST0000001", fake.persist.receiver_serial)
		end)

		it("keeps Not read yet and works when the receiver does not answer VIALL2?", function()
			boot_with({ power = "on", identity = false })
			assert.are.equal("Not read yet", last_update(fake, "Receiver Identity"))
			ReceivedFromProxy(5001, "SET_VOLUME_LEVEL", { OUTPUT = "7000", LEVEL = "30" })
			fake.clock:advance(2000)
			assert.is_true(wrote("MV30"))
		end)

		it("blocks control from a different receiver until confirmed", function()
			boot_with({ power = "on", serial = "DNTEST0000002" }, { receiver_serial = "DNTEST0000001" })
			assert.are.equal("Receiver changed: run Confirm New Receiver", last_update(fake, "Receiver Identity"))
			ReceivedFromProxy(5001, "SET_VOLUME_LEVEL", { OUTPUT = "7000", LEVEL = "30" })
			ExecuteCommand("Dimmer", { Brightness = "Dark" })
			ExecuteCommand("LUA_ACTION", { ACTION = "Receiver Standby" })
			fake.clock:advance(3000)
			assert.is_false(wrote("MV30"))
			assert.is_false(wrote("DIM DAR"))
			assert.is_false(wrote("PWSTANDBY"))
			ExecuteCommand("LUA_ACTION", { ACTION = "Confirm New Receiver" })
			assert.are.equal("DNTEST0000002", fake.persist.receiver_serial)
			ReceivedFromProxy(5001, "SET_VOLUME_LEVEL", { OUTPUT = "7000", LEVEL = "30" })
			fake.clock:advance(2000)
			assert.is_true(wrote("MV30"))
			for _, l in ipairs(fake.logs) do
				assert.is_nil(tostring(l.msg):find("DNTEST", 1, true), l.msg)
			end
		end)

		it("reads the receiver again on Refresh State", function()
			boot_with({ power = "on" })
			local before = 0
			for _, e in ipairs(writes(rcv)) do
				if e.line == "VIALL2?" then
					before = before + 1
				end
			end
			ExecuteCommand("LUA_ACTION", { ACTION = "Refresh State" })
			fake.clock:advance(25000)
			local after = 0
			for _, e in ipairs(writes(rcv)) do
				if e.line == "VIALL2?" then
					after = after + 1
				end
			end
			assert.are.equal(before + 1, after)
		end)

		it("reconnects at once on an SDDP status event while refused", function()
			boot({ power = "on" })
			rcv:refuse_next(2)
			fake.clock:advance(8000)
			assert.are.equal("Refused: another client may hold the receiver", last_update(fake, "Connection"))
			OnSystemEvent("")
			fake.clock:advance(3000)
			assert.are.equal("Connected", last_update(fake, "Connection"))
		end)

		it("refuses control until this connection's serial is read (#24 review)", function()
			boot({ power = "on", serial = "DNTEST0000002" }, { persist = { receiver_serial = "DNTEST0000001" } })
			-- before the link is up and before VIALL2? is answered
			ReceivedFromProxy(5001, "SET_VOLUME_LEVEL", { OUTPUT = "7000", LEVEL = "30" })
			fake.clock:advance(10000)
			assert.is_false(wrote("MV30"))
			assert.are.equal("VIALL2?", writes(rcv)[1].line)
			assert.are.equal("Receiver changed: run Confirm New Receiver", last_update(fake, "Receiver Identity"))
		end)

		it("never logs the serial with Debug Mode on, even after a late reply", function()
			boot_with({ power = "on" })
			Properties["Debug Mode"] = "On"
			OnPropertyChanged("Debug Mode")
			ExecuteCommand("LUA_ACTION", { ACTION = "Refresh State" })
			rcv.serial = "DNTEST0000009"
			ExecuteCommand("LUA_ACTION", { ACTION = "Refresh State" })
			fake.clock:advance(25000)
			for _, l in ipairs(fake.logs) do
				assert.is_nil(tostring(l.msg):find("DNTEST", 1, true), l.msg)
			end
			for _, p in ipairs(fake.printed) do
				assert.is_nil(tostring(p):find("DNTEST", 1, true), tostring(p))
			end
		end)

		it("throttles SDDP retries from other devices' events", function()
			boot({ power = "on" })
			rcv:refuse_next(2)
			fake.clock:advance(8000)
			local function connects()
				local n = 0
				for _, e in ipairs(fake.net) do
					if e.call == "connect" then
						n = n + 1
					end
				end
				return n
			end
			OnSystemEvent("")
			local n = connects()
			rcv:refuse_next(5)
			fake.clock:advance(1500)
			OnSystemEvent("")
			OnSystemEvent("")
			assert.are.equal(n, connects())
		end)

		it("ignores an SDDP status event while connected", function()
			boot_with({ power = "on" })
			local n = #fake.net
			OnSystemEvent("")
			assert.are.equal(n, #fake.net)
		end)
	end)

	describe("panel follows room light (#25)", function()
		local function wrote(line)
			for _, e in ipairs(writes(rcv)) do
				if e.line == line then
					return true
				end
			end
			return false
		end

		local function boot_bound(props)
			local p = { ["Debug Mode"] = "Off", ["Panel Follows Room Light"] = "On" }
			for k, v in pairs(props or {}) do
				p[k] = v
			end
			boot({ power = "on" }, {
				properties = p,
				bound = { ["1001:6002"] = 77 },
				persist = { ambient_source = "77:202" },
			})
			fake.clock:advance(10000)
		end

		local function reading(level, group)
			ExecuteCommand("AMBIENT_LIGHT_LEVEL", { GROUP = group or "77", LEVEL = tostring(level), TARGET = "1" })
		end

		it("re-binds the dealer's wall device 30 s after start", function()
			boot_bound()
			fake.clock:advance(25000)
			assert.are.equal("unbind", fake.binds[1].call)
			assert.are.same(
				{ "bind", 77, 202, 1001, 6002, "AMBIENT_LEVEL" },
				{ fake.binds[2].call, fake.binds[2].provider, fake.binds[2].provider_binding, fake.binds[2].consumer,
					fake.binds[2].consumer_binding, fake.binds[2].class }
			)
		end)

		it("dims the panel in a dark room once the range is learned", function()
			boot_bound()
			OnBindingChanged(6002, "AMBIENT_LEVEL", true, 77, 400)
			fake.clock:advance(6000)
			reading(200)
			reading(3)
			fake.clock:advance(2000)
			assert.is_true(wrote("DIM DAR"))
			assert.are.equal("3: Dark", last_update(fake, "Room Light"))
		end)

		it("does nothing with the property Off, or for another device", function()
			boot_bound({ ["Panel Follows Room Light"] = "Off" })
			OnBindingChanged(6002, "AMBIENT_LEVEL", true, 77, 400)
			fake.clock:advance(6000)
			reading(200)
			reading(3)
			reading(3, "99")
			fake.clock:advance(2000)
			assert.is_false(wrote("DIM DAR"))
		end)

		it("pauses after a manual Dimmer command until the receiver powers on", function()
			boot_bound()
			OnBindingChanged(6002, "AMBIENT_LEVEL", true, 77, 400)
			fake.clock:advance(6000)
			reading(200)
			ExecuteCommand("Dimmer", { Brightness = "Dim" })
			fake.clock:advance(2000)
			assert.is_truthy(last_update(fake, "Room Light"):find("paused", 1, true))
			reading(3)
			fake.clock:advance(2000)
			assert.is_false(wrote("DIM DAR"))
		end)

		it("takes readings even while the identity gate is closed", function()
			boot({ power = "on", serial = "DNTEST0000002" }, {
				persist = { receiver_serial = "DNTEST0000001" },
				properties = { ["Debug Mode"] = "Off", ["Panel Follows Room Light"] = "On" },
			})
			fake.clock:advance(10000)
			OnBindingChanged(6002, "AMBIENT_LEVEL", true, 77, 400)
			fake.clock:advance(6000)
			reading(200)
			reading(3)
			fake.clock:advance(2000)
			assert.are.equal("3: Dark", last_update(fake, "Room Light"))
			assert.is_false(wrote("DIM DAR"))
		end)
	end)

	it("never sends SYRST", function()
		boot({ power = "on" })
		fake.clock:advance(20000)
		for _, e in ipairs(writes(rcv)) do
			assert.is_nil(tostring(e.line):find("SYRST", 1, true))
		end
	end)
end)

describe("session timing with a slow Command Spacing (review of #10)", function()
	local fake, rcv, s, changes, refused

	before_each(function()
		fresh_modules()
		fake = fake_c4.install({})
		rcv = fake_receiver.new(fake.clock, { power = "on" })
		fake:attach_receiver(rcv)
		local runtime = require("dn.runtime")
		changes, refused = {}, {}
		s = require("dn.session").new(runtime.deps(), runtime.net(), {
			on_change = function(path)
				table.insert(changes, path)
			end,
			on_refused = function(name)
				table.insert(refused, name)
			end,
		}, { spacing_ms = 500 })
		rawset(_G, "ReceivedFromNetwork", function(_, _, d)
			s:data(d)
		end)
		rawset(_G, "OnConnectionStatusChanged", function(_, _, st)
			s:status(st == "ONLINE")
		end)
		s:start()
	end)

	after_each(function()
		s:stop()
		rawset(_G, "ReceivedFromNetwork", nil)
		rawset(_G, "OnConnectionStatusChanged", nil)
		fake_c4.uninstall(fake)
	end)

	it("keeps the whole connect read silent", function()
		fake.clock:advance(40000)
		assert.is_false(s:silent())
		assert.are.same({}, changes)
	end)

	it("starts the echo deadline when the set is written, not when it is queued", function()
		fake.clock:advance(1500)
		s:set("MV33", { kind = "volume", key = "MV", name = "Volume" }, "main.volume", 33)
		fake.clock:advance(40000)
		assert.are.same({}, refused)
		assert.are.equal(33, s:state():get("main.volume"))
	end)

	it("still reports a set the receiver never echoes", function()
		fake.clock:advance(40000)
		rcv:set_greyed("BAS", true)
		s:set("PSBAS 52", { kind = "set", key = "PSBAS", name = "Bass" }, "settings.BAS", 1)
		fake.clock:advance(6000)
		assert.are.same({ "Bass" }, refused)
	end)
end)

describe("session connect read details (#12)", function()
	it("does not end the connect read on the Zone 2 CVEND", function()
		local session = require("dn.session")
		local z2, main
		for i, q in ipairs(session.PROBE) do
			if q == "Z2CV?" then
				z2 = i
			elseif q == "CV?" then
				main = i
			end
		end
		assert.is_true(z2 < main)
		local parser = require("dn.parser")
		assert.are.equal("zone2", parser.parse("Z2CVEND").zone)
	end)
end)

describe("session:set with a table of allowed echoes (stage2-design 4.1, R37)", function()
	local fake, rcv, s, refused

	before_each(function()
		fresh_modules()
		fake = fake_c4.install({})
		-- no BT on this receiver's list: SIBT is ignored, so only the NET echo the spec emits answers
		rcv = fake_receiver.new(fake.clock, {
			power = "on",
			inputs = { "CD", "BD", "SAT/CBL", "NET" },
		})
		fake:attach_receiver(rcv)
		local runtime = require("dn.runtime")
		refused = {}
		s = require("dn.session").new(fake.deps(), runtime.net(), {
			on_refused = function(name, _, expected)
				table.insert(refused, { name = name, expected = expected })
			end,
		})
		rawset(_G, "ReceivedFromNetwork", function(_, _, d)
			s:data(d)
		end)
		rawset(_G, "OnConnectionStatusChanged", function(_, _, st)
			s:status(st == "ONLINE")
		end)
		s:start()
		fake.clock:advance(25000)
	end)

	after_each(function()
		s:stop()
		rawset(_G, "ReceivedFromNetwork", nil)
		rawset(_G, "OnConnectionStatusChanged", nil)
		fake_c4.uninstall(fake)
	end)

	local function set_bt()
		s:set("SIBT", { kind = "input", key = "SI0", name = "Input" }, "main.input", { "BT", "NET" })
	end

	it("clears the pending set on an echo of any allowed value", function()
		set_bt()
		fake.clock:advance(200)
		rcv:emit("SINET")
		fake.clock:advance(6000)
		assert.are.same({}, refused)
		assert.are.equal("NET", s:state():get("main.input"))
	end)

	it("clears it when the echoed value equals the state already held", function()
		rcv:front_panel("SINET")
		fake.clock:advance(500)
		set_bt()
		fake.clock:advance(200)
		rcv:emit("SINET")
		fake.clock:advance(6000)
		assert.are.same({}, refused)
	end)

	it("still refuses when the echo is none of the allowed values", function()
		set_bt()
		fake.clock:advance(200)
		rcv:emit("SICD")
		fake.clock:advance(6000)
		assert.are.equal(1, #refused)
		assert.are.equal("Input", refused[1].name)
		assert.are.same({ "BT", "NET" }, refused[1].expected)
	end)

	it("keeps a single expected value working as before", function()
		s:set("SIBD", { kind = "input", key = "SI0", name = "Input" }, "main.input", "BD")
		fake.clock:advance(6000)
		assert.are.same({}, refused)
		assert.are.equal("BD", s:state():get("main.input"))
	end)
end)

describe("driver.lua with the receiver proxy (#15)", function()
	local fake, rcv

	before_each(function()
		fresh_modules()
		package.loaded["dn.avproxy"] = nil
		package.loaded["dn.volume"] = nil
		package.loaded["dn.inputs"] = nil
		fake = fake_c4.install({})
		rcv = fake_receiver.new(fake.clock, { power = "standby" })
		fake:attach_receiver(rcv)
		dofile("src/realavr_x2600h/driver.lua")
		OnDriverInit()
		OnDriverLateInit()
		fake.clock:advance(10000)
	end)

	after_each(function()
		OnDriverDestroyed()
		fake_c4.uninstall(fake)
	end)

	it("turns the main zone on and selects the input a room asks for", function()
		ReceivedFromProxy(5001, "CONNECT_OUTPUT", { OUTPUT = "4000" })
		ReceivedFromProxy(5001, "SET_INPUT", { INPUT = "1004", OUTPUT = "4000" })
		fake.clock:advance(10000)
		local sent = {}
		for _, e in ipairs(rcv:log()) do
			if e.dir == "rx" then
				sent[e.line] = true
			end
		end
		assert.is_true(sent.ZMON)
		assert.is_true(sent.SIGAME)
		local io = false
		for _, p in ipairs(fake.proxy) do
			if p.command == "INPUT_OUTPUT_CHANGED" and tostring(p.params.INPUT) == "1004" then
				io = true
			end
		end
		assert.is_true(io)
	end)

	it("ignores the proxy's plain OFF (D24)", function()
		ReceivedFromProxy(5001, "CONNECT_OUTPUT", { OUTPUT = "4000" })
		fake.clock:advance(10000)
		local before = #rcv:log()
		ReceivedFromProxy(5001, "OFF", {})
		fake.clock:advance(2000)
		for i = before + 1, #rcv:log() do
			assert.are_not.equal("ZMOFF", rcv:log()[i].line)
		end
	end)

	local function received(line)
		for _, e in ipairs(rcv:log()) do
			if e.dir == "rx" and e.line == line then
				return true
			end
		end
		return false
	end

	it("routes a surround mode on 5001 to dn.sound (stage 3)", function()
		ReceivedFromProxy(5001, "CONNECT_OUTPUT", { OUTPUT = "4000" })
		fake.clock:advance(10000)
		ReceivedFromProxy(5001, "SET_SURROUND_MODE", { SURROUND_MODE = "21606", OUTPUT = "4000" })
		fake.clock:advance(2000)
		assert.is_true(received("MSSTEREO"))
	end)

	it("routes a tuner channel on 5002 to dn.tuner (stage 3)", function()
		ReceivedFromProxy(5001, "CONNECT_OUTPUT", { OUTPUT = "4000" })
		fake.clock:advance(10000)
		ReceivedFromProxy(5002, "SET_CHANNEL", { CHANNEL = "105.7" })
		fake.clock:advance(2000)
		assert.is_true(received("TFAN010570"))
	end)

	it("runs a Programming command and keeps its variable (stage 3)", function()
		ReceivedFromProxy(5001, "CONNECT_OUTPUT", { OUTPUT = "4000" })
		fake.clock:advance(10000)
		ExecuteCommand("Dimmer", { Brightness = "Dark" })
		fake.clock:advance(2000)
		assert.is_true(received("DIM DAR"))
		assert.are.equal("Dark", fake.variables.DIMMER)
		assert.is_false(TestCondition("NO_SUCH_CONDITION", {}))
	end)

	it("runs the Receiver Standby action", function()
		ExecuteCommand("LUA_ACTION", { ACTION = "Receiver Standby" })
		fake.clock:advance(2000)
		local found = false
		for _, e in ipairs(rcv:log()) do
			if e.dir == "rx" and e.line == "PWSTANDBY" then
				found = true
			end
		end
		assert.is_true(found)
	end)
end)

describe("driver.lua with the on-screen displays (#28)", function()
	local fake, web_writes

	before_each(function()
		fresh_modules()
		package.loaded["dn.osd"] = nil
		package.loaded["dn.websetup"] = nil
		web_writes = {}
		local info = 1
		fake = fake_c4.install({
			web = function(url)
				local data = url:match("set_config%?type=7&data=(.*)$")
				if data then
					web_writes[#web_writes + 1] = data
					info = tonumber(data:match("%%3CInfo%%3E(%d)")) or info
					return 200, ""
				elseif url:find("/ajax/video/get_config?type=7", 1, true) then
					return 200, "<OnScreenDisplay><Volume>2</Volume><Info>" .. info
						.. "</Info><NowPlaying>1</NowPlaying></OnScreenDisplay>"
				end
				return 200, "<ECO><OnScreenDisplay>3</OnScreenDisplay></ECO><Notifications><Alerts>1</Alerts></Notifications>"
			end,
		})
		local rcv = fake_receiver.new(fake.clock, { power = "on" })
		fake:attach_receiver(rcv)
		dofile("src/realavr_x2600h/driver.lua")
		OnDriverInit()
		OnDriverLateInit()
		fake.clock:advance(10000)
	end)

	after_each(function()
		OnDriverDestroyed()
		fake_c4.uninstall(fake)
	end)

	it("reads the receiver after connecting, then applies a property change and fills the variable", function()
		assert.are.equal("Volume Top, Info On, Now Playing Always On, ECO meter Off, Alerts On",
			fake.properties["On-Screen Display"])
		assert.are.equal(0, #web_writes)
		assert.are.equal("On", fake.variables["INFO_OSD"])
		Properties["Info OSD"] = "Off"
		OnPropertyChanged("Info OSD")
		fake.clock:advance(25000)
		assert.are.same({ "%3COnScreenDisplay%3E%3CInfo%3E0%3C%2FInfo%3E%3C%2FOnScreenDisplay%3E" }, web_writes)
		assert.are.equal("Off", fake.variables["INFO_OSD"])
		assert.is_truthy(fake.urls[1].url:find("^https://10%.0%.2%.170:10443/ajax/"))
	end)

	it("runs the Set Info OSD Programming command", function()
		ExecuteCommand("Set Info OSD", { State = "Off" })
		fake.clock:advance(5000)
		assert.are.equal(1, #web_writes)
	end)
end)

describe("driver.lua with the speaker layout (#57)", function()
	local fake, reads

	local function fixture(name)
		local f = assert(io.open("tests/fixtures/" .. name .. ".xml", "rb"))
		local body = f:read("*a")
		f:close()
		return body
	end

	before_each(function()
		fresh_modules()
		for _, m in ipairs({ "dn.osd", "dn.websetup", "dn.speakers" }) do
			package.loaded[m] = nil
		end
		reads = 0
		fake = fake_c4.install({
			web = function(url)
				if url:find("/ajax/speakers/get_config?type=3", 1, true) then
					reads = reads + 1
					return 200, fixture("speakers_5_x_2")
				end
				return 200, "<ECO><OnScreenDisplay>3</OnScreenDisplay></ECO>"
			end,
		})
		fake:attach_receiver(fake_receiver.new(fake.clock, { power = "on" }))
		dofile("src/realavr_x2600h/driver.lua")
		OnDriverInit()
		OnDriverLateInit()
		fake.clock:advance(10000)
	end)

	after_each(function()
		OnDriverDestroyed()
		fake_c4.uninstall(fake)
	end)

	it("reads the layout after connecting and shows it in the Speaker Layout property", function()
		assert.are.equal(1, reads)
		assert.are.equal("5.0.2: front, center, surround, front height", fake.properties["Speaker Layout"])
	end)

	it("reads again on Refresh State", function()
		ExecuteCommand("LUA_ACTION", { ACTION = "Refresh State" })
		fake.clock:advance(1000)
		assert.are.equal(2, reads)
	end)

	it("refuses DTS Virtual:X for the layout it read, naming why, and sends nothing", function()
		local before = #fake.sent
		ReceivedFromProxy(5001, "SET_SURROUND_MODE", { SURROUND_MODE = 30052 })
		fake.clock:advance(2000)
		assert.are.equal(before, #fake.sent)
		assert.is_truthy(fake.properties["Last Refused"]:find("^DTS Virtual:X: needs no height speakers at "))
	end)

	it("sends a mode without a rule", function()
		local before = #fake.sent
		ReceivedFromProxy(5001, "SET_SURROUND_MODE", { SURROUND_MODE = 21606 })
		fake.clock:advance(2000)
		assert.is_true(#fake.sent > before)
	end)
end)
