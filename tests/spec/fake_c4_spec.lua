-- RealAVR: specs for the fake DriverWorks runtime. Copyright 2026 Cory Fair.
-- Apache-2.0. Written for this project.

local fake_c4 = require("helpers.fake_c4")
local fake_receiver = require("helpers.fake_receiver")

describe("fake_c4 clock", function()
	local clock

	before_each(function()
		clock = fake_c4.new_clock()
	end)

	it("starts at the given time and advances it", function()
		assert.are.equal(0, clock:now())
		clock:advance(250)
		assert.are.equal(250, clock:now())
		assert.are.equal(1000, fake_c4.new_clock(1000):now())
	end)

	it("fires due timers in time order with the clock at their due time", function()
		local seen = {}
		clock:after(300, function()
			seen[#seen + 1] = { "c", clock:now() }
		end)
		clock:after(100, function()
			seen[#seen + 1] = { "a", clock:now() }
		end)
		clock:after(200, function()
			seen[#seen + 1] = { "b", clock:now() }
		end)
		clock:advance(250)
		assert.are.same({ { "a", 100 }, { "b", 200 } }, seen)
		assert.are.equal(250, clock:now())
		clock:advance(50)
		assert.are.same({ "c", 300 }, seen[3])
	end)

	it("fires timers due at the same time in the order they were armed", function()
		local seen = {}
		for _, name in ipairs({ "first", "second", "third" }) do
			clock:after(100, function()
				seen[#seen + 1] = name
			end)
		end
		clock:advance(100)
		assert.are.same({ "first", "second", "third" }, seen)
	end)

	it("fires repeating timers every interval, as often as they fit", function()
		local times = {}
		clock:every(100, function()
			times[#times + 1] = clock:now()
		end)
		clock:advance(350)
		assert.are.same({ 100, 200, 300 }, times)
		clock:advance(50)
		assert.are.same({ 100, 200, 300, 400 }, times)
	end)

	it("passes (timer, 0 skips) to a repeating callback and (timer) to a one-shot", function()
		local args = {}
		local once = clock:after(10, function(...)
			args.once = select("#", ...)
		end)
		local rep = clock:every(10, function(timer, skips)
			args.rep = { timer, skips }
		end)
		clock:advance(10)
		assert.are.equal(1, args.once)
		assert.are.equal(rep, args.rep[1])
		assert.are.equal(0, args.rep[2])
		assert.is_truthy(once)
	end)

	it("runs timers armed by callbacks when they fall inside the same advance", function()
		local seen = {}
		clock:after(100, function()
			seen[#seen + 1] = "outer@" .. clock:now()
			clock:after(50, function()
				seen[#seen + 1] = "inner@" .. clock:now()
			end)
			clock:after(500, function()
				seen[#seen + 1] = "late"
			end)
		end)
		clock:advance(200)
		assert.are.same({ "outer@100", "inner@150" }, seen)
		clock:advance(400)
		assert.are.equal("late", seen[3])
	end)

	it("lets a repeating timer cancel itself from its callback", function()
		local n = 0
		clock:every(10, function(timer)
			n = n + 1
			if n == 3 then
				timer:Cancel()
			end
		end)
		clock:advance(1000)
		assert.are.equal(3, n)
		assert.are.equal(0, clock:pending())
	end)

	it("never fires a cancelled timer, with either method name", function()
		local fired = {}
		local a = clock:after(10, function()
			fired.a = true
		end)
		local b = clock:after(10, function()
			fired.b = true
		end)
		a:Cancel()
		b:cancel()
		clock:advance(100)
		assert.are.same({}, fired)
	end)

	it("fires a zero-delay timer at the next advance and counts pending timers", function()
		local hit = false
		clock:after(0, function()
			hit = true
		end)
		clock:after(500, function() end)
		assert.are.equal(2, clock:pending())
		clock:advance(0)
		assert.is_true(hit)
		assert.are.equal(1, clock:pending())
	end)

	it("rejects a repeating timer with no interval", function()
		assert.has_error(function()
			clock:every(0, function() end)
		end)
	end)
end)

describe("fake_c4 C4 calls", function()
	local fake

	before_each(function()
		fake = fake_c4.install({ version = "9" })
	end)

	after_each(function()
		fake_c4.uninstall(fake)
	end)

	it("keeps the install/uninstall API of the skeleton spec", function()
		assert.are.equal("9", C4:GetDriverConfigInfo("version"))
		C4:UpdateProperty("Driver Version", "9")
		assert.are.equal("9", fake.properties["Driver Version"])
		assert.are.equal("9", Properties["Driver Version"])
		print("hello")
		assert.are.same({ "hello" }, fake.printed)
	end)

	it("restores the globals on uninstall", function()
		fake_c4.uninstall(fake)
		assert.is_nil(C4)
		assert.is_nil(Properties)
		fake = fake_c4.install()
	end)

	it("SetTimer fires on the virtual clock and returns a cancellable handle", function()
		local hit
		local timer = C4:SetTimer(1000, function(t)
			hit = t
		end)
		fake.clock:advance(999)
		assert.is_nil(hit)
		fake.clock:advance(1)
		assert.are.equal(timer, hit)
	end)

	it("SetTimer with repeat fires again and again until cancelled", function()
		local n = 0
		local timer = C4:SetTimer(100, function(_, skips)
			n = n + 1 + skips
		end, true)
		fake.clock:advance(500)
		assert.are.equal(5, n)
		timer:Cancel()
		fake.clock:advance(500)
		assert.are.equal(5, n)
	end)

	it("SetTimer cancelled before it fires never fires", function()
		local hit = false
		local timer = C4:SetTimer(100, function()
			hit = true
		end)
		timer:Cancel()
		fake.clock:advance(1000)
		assert.is_false(hit)
	end)

	it("SetTimer refuses a delay that is not greater than 0", function()
		assert.has_error(function()
			C4:SetTimer(0, function() end)
		end)
		assert.has_error(function()
			C4:SetTimer(-5, function() end, true)
		end)
	end)

	it("GetTime gives milliseconds since the epoch, moving with the clock", function()
		local t0 = C4:GetTime()
		fake.clock:advance(1500)
		assert.are.equal(t0 + 1500, C4:GetTime())
	end)

	it("GetTime honours the units and the fractional flag", function()
		fake.epoch_ms = 0
		fake.clock:advance(90000)
		assert.are.equal(90, C4:GetTime("s"))
		assert.are.equal(1, C4:GetTime("min"))
		assert.are.equal(1.5, C4:GetTime("min", true))
		assert.are.equal(90000, C4:GetTime("bogus"))
	end)

	it("records UpdateProperty, SendToProxy, FireEvent, AddVariable and SetVariable", function()
		C4:UpdateProperty("Receiver Name", "AVR")
		C4:SendToProxy(5001, "VOLUME_LEVEL_CHANGED", { LEVEL = 40 }, "NOTIFY")
		C4:FireEvent("Power On")
		C4:AddVariable("Volume", "40", "NUMBER", true, false)
		C4:SetVariable("Volume", "42")
		fake.clock:advance(10)
		C4:SetVariable("Volume", "44")

		assert.are.same({ name = "Receiver Name", value = "AVR", at = 0 }, fake.updates[1])
		assert.are.equal(5001, fake.proxy[1].binding)
		assert.are.equal("VOLUME_LEVEL_CHANGED", fake.proxy[1].command)
		assert.are.equal(40, fake.proxy[1].params.LEVEL)
		assert.are.equal("NOTIFY", fake.proxy[1].message)
		assert.are.equal("Power On", fake.fired[1].name)
		assert.are.equal("Volume", fake.variable_adds[1].name)
		assert.are.equal("NUMBER", fake.variable_adds[1].type)
		assert.is_true(fake.variable_adds[1].read_only)
		assert.are.equal(2, #fake.variable_sets)
		assert.are.equal(10, fake.variable_sets[2].at)
		assert.are.equal("44", fake.variables.Volume)
		assert.are.equal("44", C4:GetVariable("Volume"))
	end)

	it("records CreateNetworkConnection, NetConnect and NetDisconnect with no receiver", function()
		C4:CreateNetworkConnection(6001, "10.0.2.170", "TCP")
		C4:NetConnect(6001, 23)
		C4:NetDisconnect(6001, 23)
		C4:SendToNetwork(6001, 23, "PW?\r")
		assert.are.equal("create", fake.net[1].call)
		assert.are.equal("10.0.2.170", fake.net[1].address)
		assert.are.equal("connect", fake.net[2].call)
		assert.are.equal("disconnect", fake.net[3].call)
		assert.are.equal("PW?\r", fake.sent[1].data)
		assert.is_nil(fake.sent[1].delivered)
	end)

	describe("deps", function()
		it("gives now, after and log on the virtual clock", function()
			local deps = fake.deps()
			fake.clock:advance(40)
			assert.are.equal(40, deps.now())
			local hit
			local handle = deps.after(100, function()
				hit = deps.now()
			end)
			fake.clock:advance(100)
			assert.are.equal(140, hit)
			local cancelled = false
			local h2 = deps.after(100, function()
				cancelled = true
			end)
			h2:cancel()
			fake.clock:advance(500)
			assert.is_false(cancelled)
			assert.is_truthy(handle)
			deps.log.info("one")
			deps.log.debug("two")
			assert.are.equal("info", fake.logs[1].level)
			assert.are.equal("two", fake.logs[2].msg)
		end)
	end)
end)

describe("fake_c4 network", function()
	local fake, rcv, status, chunks

	local function connect()
		C4:NetConnect(6001, 23)
		fake.clock:advance(fake.connect_delay_ms)
	end

	local function setup(opts, rcv_opts)
		fake = fake_c4.install(opts)
		rcv = fake_receiver.new(fake.clock, rcv_opts)
		fake:attach_receiver(rcv)
		status, chunks = {}, {}
		_G.OnConnectionStatusChanged = function(binding, port, s)
			status[#status + 1] = { binding, port, s, fake.clock:now() }
		end
		_G.ReceivedFromNetwork = function(binding, port, data)
			chunks[#chunks + 1] = { binding, port, data }
		end
	end

	after_each(function()
		_G.OnConnectionStatusChanged = nil
		_G.ReceivedFromNetwork = nil
		fake_c4.uninstall(fake)
	end)

	it("answers NetConnect with ONLINE after a short virtual delay", function()
		setup()
		C4:NetConnect(6001, 23)
		fake.clock:advance(fake.connect_delay_ms - 1)
		assert.are.same({}, status)
		fake.clock:advance(1)
		assert.are.same({ { 6001, 23, "ONLINE", fake.connect_delay_ms } }, status)
		assert.is_true(fake.connected)
	end)

	it("gives no status at all when the receiver does not answer", function()
		setup()
		rcv:unreachable(true)
		C4:NetConnect(6001, 23)
		fake.clock:advance(60000)
		assert.are.same({}, status)
		assert.is_false(fake.connected)
	end)

	it("ignores connects to other bindings and ports", function()
		setup()
		C4:NetConnect(6002, 80)
		fake.clock:advance(1000)
		assert.are.same({}, status)
	end)

	it("sends ONLINE then OFFLINE when the receiver refuses", function()
		setup(nil, { refuse_delay_ms = 100 })
		rcv:refuse_next(1)
		connect()
		fake.clock:advance(100)
		assert.are.equal("ONLINE", status[1][3])
		assert.are.equal("OFFLINE", status[2][3])
		assert.is_false(fake.connected)
		connect()
		fake.clock:advance(1000)
		assert.are.equal(3, #status)
		assert.is_true(fake.connected)
	end)

	it("routes SendToNetwork to the receiver only while connected", function()
		setup(nil, { answer_delay_ms = 30 })
		C4:SendToNetwork(6001, 23, "PW?\r")
		fake.clock:advance(1000)
		assert.is_false(fake.sent[1].delivered or false)
		assert.are.same({}, chunks)

		connect()
		C4:SendToNetwork(6001, 23, "PW?\r")
		assert.is_true(fake.sent[2].delivered)
		fake.clock:advance(30)
		assert.are.same({ { 6001, 23, "PWON\r" } }, chunks)
		assert.are.same({ "PWON\r" }, fake.received)
	end)

	it("delivers receiver data to ReceivedFromNetwork as it arrives", function()
		setup()
		connect()
		rcv:emit("MV45")
		rcv:emit("MUOFF")
		assert.are.same({ { 6001, 23, "MV45\r" }, { 6001, 23, "MUOFF\r" } }, chunks)
	end)

	it("splits chunks at seeded random points without losing or reordering bytes", function()
		setup({ split_seed = 7 })
		connect()
		local expect = {}
		for i = 1, 12 do
			rcv:emit("MV" .. (40 + i))
			expect[#expect + 1] = "MV" .. (40 + i) .. "\r"
		end
		assert.is_true(#chunks > 12)
		local all = {}
		for _, c in ipairs(chunks) do
			all[#all + 1] = c[3]
		end
		assert.are.equal(table.concat(expect), table.concat(all))
	end)

	it("repeats the same cuts for the same seed and differs for another", function()
		local function run(seed)
			setup({ split_seed = seed })
			connect()
			for i = 1, 6 do
				rcv:emit("CVFL 5" .. i)
			end
			local out = {}
			for _, c in ipairs(chunks) do
				out[#out + 1] = c[3]
			end
			_G.OnConnectionStatusChanged = nil
			_G.ReceivedFromNetwork = nil
			fake_c4.uninstall(fake)
			return table.concat(out, "|")
		end
		local a, b, c = run(3), run(3), run(4)
		assert.are.equal(a, b)
		assert.are_not.equal(a, c)
		setup()
	end)

	it("lets a test switch splitting on and off with set_split", function()
		setup()
		connect()
		fake:set_split(11)
		rcv:emit("PWON")
		rcv:emit("ZMON")
		local n = #chunks
		assert.is_true(n > 2)
		fake:set_split(nil)
		rcv:emit("MUOFF")
		assert.are.equal(n + 1, #chunks)
	end)

	it("delivers nothing and fires no status while the socket is closed", function()
		setup()
		rcv:emit("PWON")
		assert.are.same({}, chunks)
	end)

	it("reports OFFLINE when the receiver drops the link", function()
		setup()
		connect()
		rcv:drop()
		assert.are.equal("OFFLINE", status[#status][3])
		assert.is_false(fake.connected)
		C4:SendToNetwork(6001, 23, "PW?\r")
		assert.is_falsy(fake.sent[1].delivered)
	end)

	it("reports OFFLINE one ms after NetDisconnect and closes the receiver side", function()
		setup()
		connect()
		C4:NetDisconnect(6001, 23)
		assert.are.equal(1, #status)
		fake.clock:advance(1)
		assert.are.equal("OFFLINE", status[2][3])
		assert.is_false(rcv.connected)
		assert.are.equal("disconnect", fake.net[#fake.net].call)
	end)

	it("cancels a connect that has not completed when NetDisconnect comes first", function()
		setup()
		C4:NetConnect(6001, 23)
		C4:NetDisconnect(6001, 23)
		fake.clock:advance(1000)
		assert.are.same({}, status)
	end)

	it("takes the receiver as an install option", function()
		fake = fake_c4.install()
		local r = fake_receiver.new(fake.clock)
		fake_c4.uninstall(fake)
		fake = fake_c4.install({ receiver = r })
		assert.are.equal(r, fake.receiver)
	end)
end)
