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
